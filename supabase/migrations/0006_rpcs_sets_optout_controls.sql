-- Auction Arena: Migration 0006 — All Upgraded Server-Side RPCs
-- Covers:
--   - Identity (set_profile_name, get_profile)
--   - Role-based sets (6-10 players, marquee-first) & per-room random seed shuffling
--   - Lobby upgrades (room_name, timer presets 10/15/20/30/45, rule presets, ready toggle,
--     spectators, kick with leader confirmation, transfer host, leave room, rematch)
--   - Host controls (pause, resume, skip lot, end auction)
--   - Not interested / opt-out (auto-marks ineligible franchises, auto-skip / auto-award)
--   - Server-side expired-lot fallback (auto_close_expired_lots) for pg_cron
--   - Live chat (send_chat_message with 1.5s rate limit, get_chat_messages last 100)
--   - Lot bid history (get_lot_bids) & team-filterable sales log (get_sales_log)
--   - Ranking (claimed-only in Mega, separate unclaimed in IPL 2027, min-squad warnings)
--   - Public shareable results (get_public_results)
-- Safe on live DB (create or replace, locked search_path = public, zero drops of tables).

-- ============================================================================
-- 1. PROFILE RPCs
-- ============================================================================
create or replace function public.set_profile_name(p_name text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_clean text := public.normalize_text(p_name);
  v_err text;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  v_err := public.validate_display_name(v_clean);
  if v_err is not null then
    return jsonb_build_object('error', v_err);
  end if;

  insert into public.profiles (user_id, display_name, updated_at)
  values (v_uid, v_clean, now())
  on conflict (user_id) do update set
    display_name = excluded.display_name,
    updated_at = now();

  -- Keep waiting room host_name synced if user is host
  update public.rooms
  set host_name = v_clean, updated_at = now()
  where host_id = v_uid and status = 'waiting';

  return jsonb_build_object('error', null, 'displayName', v_clean);
end;
$$;

create or replace function public.get_profile()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_name text;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;
  select display_name into v_name from public.profiles where user_id = v_uid;
  return jsonb_build_object('error', null, 'userId', v_uid, 'displayName', v_name);
end;
$$;

-- ============================================================================
-- 2. ROLE-BASED SET BUILDER WITH PER-ROOM RANDOM SEED
--    Splits pool into sets of ~6-10 players (Batters 1, Batters 2, Wicketkeepers 1,
--    All-rounders 1, Bowlers 1, ...), marquee-first within each role, then shuffles
--    set order and player order within each set deterministically by p_seed.
-- ============================================================================
create or replace function public.build_room_sets(
  p_pool_type text,
  p_seed text
) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_role text;
  v_role_label text;
  v_role_ids bigint[];
  v_total integer;
  v_num_sets integer;
  v_chunk integer;
  v_offset integer;
  v_idx integer;
  v_slice bigint[];
  v_shuffled bigint[];
  v_sets jsonb := '[]'::jsonb;
  v_final_sets jsonb := '[]'::jsonb;
  v_all_ids bigint[] := '{}';
  v_cursor integer := 0;
  v_rec jsonb;
begin
  foreach v_role in array array['BAT', 'WK', 'AR', 'BOWL'] loop
    v_role_label := case v_role
      when 'BAT' then 'Batters'
      when 'WK' then 'Wicketkeepers'
      when 'AR' then 'All-rounders'
      else 'Bowlers'
    end;

    -- Marquee players first within each role (base price desc, rating desc, id asc)
    select array_agg(id order by base_price desc, coalesce(rating, 50) desc, id asc)
    into v_role_ids
    from public.players
    where pool_type = p_pool_type and role = v_role;

    v_total := coalesce(array_length(v_role_ids, 1), 0);
    if v_total = 0 then
      continue;
    end if;

    -- Aim for sets of ~8 players (6 to 10 range)
    v_num_sets := greatest(1, ceil(v_total::numeric / 8.0)::integer);
    v_chunk := ceil(v_total::numeric / v_num_sets::numeric)::integer;
    v_offset := 1;
    v_idx := 1;

    while v_offset <= v_total loop
      v_slice := v_role_ids[v_offset : least(v_total, v_offset + v_chunk - 1)];
      -- Shuffle inside each set deterministically using room seed
      select array_agg(pid order by md5(p_seed || ':set:' || v_role || ':' || v_idx || ':' || pid::text))
      into v_shuffled
      from unnest(v_slice) as pid;

      v_sets := v_sets || jsonb_build_array(jsonb_build_object(
        'name', v_role_label || ' ' || v_idx,
        'role', v_role,
        'count', coalesce(array_length(v_shuffled, 1), 0),
        'playerIds', to_jsonb(coalesce(v_shuffled, '{}'::bigint[])),
        'sortKey', md5(p_seed || ':order:' || v_role || ':' || v_idx)
      ));

      v_offset := v_offset + v_chunk;
      v_idx := v_idx + 1;
    end loop;
  end loop;

  -- Shuffle set order deterministically using room seed & assign startIndex
  for v_rec in
    select elem
    from jsonb_array_elements(v_sets) as elem
    order by elem->>'sortKey' asc
  loop
    v_shuffled := array(select jsonb_array_elements_text(v_rec->'playerIds')::bigint);
    v_final_sets := v_final_sets || jsonb_build_array(jsonb_build_object(
      'name', v_rec->>'name',
      'role', v_rec->>'role',
      'startIndex', v_cursor,
      'count', (v_rec->>'count')::integer,
      'playerIds', v_rec->'playerIds'
    ));
    v_all_ids := v_all_ids || coalesce(v_shuffled, '{}'::bigint[]);
    v_cursor := v_cursor + (v_rec->>'count')::integer;
  end loop;

  return jsonb_build_object(
    'playerIds', to_jsonb(v_all_ids),
    'sets', v_final_sets
  );
end;
$$;

-- ============================================================================
-- 3. INTERNAL HELPER: CHECK IF A TEAM IS INELIGIBLE TO BID ON CURRENT LOT
-- ============================================================================
create or replace function public.team_ineligible_reason(
  p_room public.rooms,
  p_team public.room_teams,
  p_player public.players
) returns text language plpgsql stable security definer set search_path = public as $$
declare
  v_squad_count integer;
  v_overseas_count integer;
  v_next_amount integer;
  v_reserve integer;
begin
  if p_team.owner_id is null then
    return 'Unclaimed franchise';
  end if;

  select count(*), count(*) filter (where p.overseas)
  into v_squad_count, v_overseas_count
  from public.squad_players sp
  join public.players p on p.id = sp.player_id
  where sp.room_id = p_room.id and sp.team_id = p_team.team_id;

  if v_squad_count >= p_room.max_squad then
    return 'Squad full';
  end if;

  if p_player.overseas and v_overseas_count >= p_room.max_overseas then
    return 'Overseas limit reached';
  end if;

  v_next_amount := public.next_bid_amount_custom(
    p_room.leader_team, p_room.current_bid, p_player.base_price,
    p_room.inc_under_100, p_room.inc_under_200, p_room.inc_under_500, p_room.inc_over_500
  );
  v_reserve := greatest(0, p_room.min_squad - v_squad_count - 1) * p_room.min_base;
  if p_team.purse - v_next_amount < v_reserve then
    return 'Insufficient purse for next bid';
  end if;

  return null;
end;
$$;

-- ============================================================================
-- 4. INTERNAL HELPER: ADVANCE / CLOSE CURRENT LOT (IDEMPOTENT)
-- ============================================================================
create or replace function public.close_current_lot_internal(
  p_room public.rooms,
  p_reason text default 'timer' -- 'timer' | 'skip' | 'all_out'
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_now timestamptz := now();
  v_player public.players%rowtype;
  v_next_player public.players%rowtype;
  v_msg text;
  v_next_lot integer;
  v_total integer;
  v_leader_name text;
begin
  select * into v_player from public.players
  where id = p_room.player_ids[p_room.current_lot + 1];

  if p_reason <> 'skip' and p_room.leader_team is not null and v_player.id is not null then
    update public.room_teams
    set purse = greatest(0, purse - p_room.current_bid)
    where room_id = p_room.id and team_id = p_room.leader_team;

    insert into public.squad_players (room_id, team_id, player_id, price, lot_index, is_retained)
    values (p_room.id, p_room.leader_team, v_player.id, p_room.current_bid, p_room.current_lot, false)
    on conflict (room_id, player_id) do nothing;

    select public.get_display_name(rt.owner_id) into v_leader_name
    from public.room_teams rt
    where rt.room_id = p_room.id and rt.team_id = p_room.leader_team;

    v_msg := 'SOLD: ' || v_player.name || ' to ' || p_room.leader_team || ' for ' || public.format_money(p_room.current_bid);

    perform public.append_system_message(
      p_room.id, p_room.code, 'sold', v_msg,
      jsonb_build_object('lot', p_room.current_lot, 'playerName', v_player.name, 'teamId', p_room.leader_team, 'price', p_room.current_bid, 'ownerName', v_leader_name)
    );
  elsif p_reason = 'skip' or p_reason = 'all_out' then
    v_msg := 'UNSOLD: ' || coalesce(v_player.name, 'Player') || ' (skipped, nobody interested)';
    perform public.append_system_message(
      p_room.id, p_room.code, 'unsold', v_msg,
      jsonb_build_object('lot', p_room.current_lot, 'playerName', coalesce(v_player.name, 'Player'), 'skipped', true)
    );
  else
    v_msg := 'UNSOLD: ' || coalesce(v_player.name, 'Player');
    perform public.append_system_message(
      p_room.id, p_room.code, 'unsold', v_msg,
      jsonb_build_object('lot', p_room.current_lot, 'playerName', coalesce(v_player.name, 'Player'))
    );
  end if;

  v_next_lot := p_room.current_lot + 1;
  v_total := coalesce(array_length(p_room.player_ids, 1), 0);

  if v_next_lot >= v_total then
    update public.rooms
    set
      status = 'done',
      is_paused = false,
      paused_remaining_ms = null,
      current_lot = v_next_lot,
      current_bid = 0,
      leader_team = null,
      opted_out_teams = '{}',
      lot_ends_at = null,
      last_event = v_msg,
      bid_seq = bid_seq + 1,
      updated_at = v_now,
      last_activity_at = v_now
    where id = p_room.id;

    perform public.compute_room_results(p_room.id);
    perform public.append_system_message(p_room.id, p_room.code, 'finished', 'Auction finished! Final rankings are ready.', null);
    return jsonb_build_object('error', null, 'message', v_msg, 'status', 'done', 'closed', true);
  end if;

  update public.rooms
  set
    current_lot = v_next_lot,
    is_paused = false,
    paused_remaining_ms = null,
    current_bid = 0,
    leader_team = null,
    opted_out_teams = '{}',
    lot_ends_at = v_now + (p_room.timer_ms || ' milliseconds')::interval,
    last_event = v_msg,
    bid_seq = bid_seq + 1,
    updated_at = v_now,
    last_activity_at = v_now
  where id = p_room.id;

  select * into v_next_player from public.players where id = p_room.player_ids[v_next_lot + 1];
  if found then
    perform public.append_system_message(
      p_room.id, p_room.code, 'intro',
      'Lot ' || (v_next_lot + 1) || ': ' || v_next_player.name || ' (' || v_next_player.role || ', base ' || public.format_money(v_next_player.base_price) || ')',
      jsonb_build_object('lot', v_next_lot, 'playerId', v_next_player.id, 'playerName', v_next_player.name)
    );
  end if;

  return jsonb_build_object('error', null, 'message', v_msg, 'status', 'live', 'closed', true, 'nextLot', v_next_lot);
end;
$$;

-- ============================================================================
-- 5. RANKING & PUBLIC RESULTS (claimed-only in Mega, separate unclaimed in IPL 2027,
--    minimum-squad warning, real recentFormIndex, shared format_money)
-- ============================================================================
create or replace function public.compute_room_results(p_room_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_room public.rooms%rowtype;
begin
  select * into v_room from public.rooms where id = p_room_id;
  if not found then return; end if;

  delete from public.room_results where room_id = p_room_id;

  with team_stats as (
    select
      rt.team_id,
      rt.purse,
      (rt.owner_id is not null) as is_claimed,
      (select count(*)::integer from public.squad_players sp where sp.room_id = p_room_id and sp.team_id = rt.team_id) as squad_count,
      coalesce((select sum(sp.price) from public.squad_players sp where sp.room_id = p_room_id and sp.team_id = rt.team_id), 0) as total_spent,
      coalesce((
        select sum(val) / 5.0 from (
          select coalesce(p.rating, 50)::numeric as val
          from public.squad_players sp
          join public.players p on p.id = sp.player_id
          where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role in ('BAT','WK','AR')
          order by coalesce(p.rating, 50) desc limit 5
        ) b
      ), 0) as batting_raw,
      coalesce((
        select sum(val) / 5.0 from (
          select coalesce(p.rating, 50)::numeric as val
          from public.squad_players sp
          join public.players p on p.id = sp.player_id
          where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role in ('BOWL','AR')
          order by coalesce(p.rating, 50) desc limit 5
        ) bw
      ), 0) as bowling_raw,
      coalesce((
        select sum(val) / 11.0 from (
          select case
            when p.stats is not null and (p.stats->>'recentFormIndex') is not null
              then (p.stats->>'recentFormIndex')::numeric
            else 50.0
          end as val
          from public.squad_players sp
          join public.players p on p.id = sp.player_id
          where sp.room_id = p_room_id and sp.team_id = rt.team_id
          order by case
            when p.stats is not null and (p.stats->>'recentFormIndex') is not null
              then (p.stats->>'recentFormIndex')::numeric
            else 50.0
          end desc limit 11
        ) rf
      ), 0) as form_raw,
      (
        select count(*)::integer
        from public.squad_players sp
        join public.players p on p.id = sp.player_id
        where sp.room_id = p_room_id and sp.team_id = rt.team_id
          and p.stats is not null and (p.stats->>'recentFormIndex') is not null
      ) as recent_data_count,
      (
        least((select count(*) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role = 'WK'), 2) +
        least((select count(*) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role = 'BAT'), 5) +
        least((select count(*) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role = 'AR'), 3) +
        least((select count(*) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role = 'BOWL'), 6)
      )::numeric / 16.0 * 100.0 as balance_raw,
      coalesce((
        select sum(val) / 7.0 from (
          select coalesce(p.rating, 50)::numeric as val
          from public.squad_players sp
          join public.players p on p.id = sp.player_id
          where sp.room_id = p_room_id and sp.team_id = rt.team_id
          order by coalesce(p.rating, 50) desc offset 11 limit 7
        ) d
      ), 0) as depth_raw,
      coalesce((
        select avg(coalesce(p.rating, 50)::numeric)
        from public.squad_players sp
        join public.players p on p.id = sp.player_id
        where sp.room_id = p_room_id and sp.team_id = rt.team_id
      ), 0) as avg_ability,
      coalesce((
        select round(avg(coalesce(p.confidence, case when p.rating is null then 0 else 1 end)) * 100)::integer
        from public.squad_players sp
        join public.players p on p.id = sp.player_id
        where sp.room_id = p_room_id and sp.team_id = rt.team_id
      ), 0) as confidence_pct
    from public.room_teams rt
    where rt.room_id = p_room_id
      -- In Mega mode, exclude unclaimed teams completely; in IPL 2027 keep them flagged separately
      and (v_room.mode = 'replay_2027' or rt.owner_id is not null)
  ),
  scored as (
    select
      team_id,
      is_claimed,
      purse,
      squad_count,
      confidence_pct,
      recent_data_count,
      (squad_count < v_room.min_squad) as under_min_squad,
      case
        when squad_count < v_room.min_squad then 'Under minimum squad (' || squad_count || '/' || v_room.min_squad || ')'
        else null
      end as min_squad_warning,
      round(batting_raw)::integer as batting,
      round(bowling_raw)::integer as bowling,
      round(form_raw)::integer as recent_form,
      round(balance_raw)::integer as balance,
      round(depth_raw)::integer as depth,
      case
        when squad_count = 0 then 0
        else least(100, greatest(0, round(
          50.0 + ((greatest(30.0, avg_ability * 5.0) - (total_spent::numeric / squad_count)) / greatest(30.0, avg_ability * 5.0)) * 50.0
        )))::integer
      end as value_score,
      round((
        batting_raw * 0.20 +
        bowling_raw * 0.20 +
        form_raw * 0.20 +
        balance_raw * 0.25 +
        depth_raw * 0.10 +
        (case
          when squad_count = 0 then 0
          else least(100, greatest(0, 50.0 + ((greatest(30.0, avg_ability * 5.0) - (total_spent::numeric / squad_count)) / greatest(30.0, avg_ability * 5.0)) * 50.0))
        end) * 0.05
      )::numeric, 1) as score
    from team_stats
  )
  insert into public.room_results (
    room_id, team_id, is_claimed, under_min_squad, min_squad_warning,
    score, batting, bowling, recent_form, balance, depth, value_score,
    confidence, squad_count, purse, rank_order, explanation
  )
  select
    p_room_id,
    team_id,
    is_claimed,
    under_min_squad,
    min_squad_warning,
    score,
    batting,
    bowling,
    recent_form,
    balance,
    depth,
    value_score,
    confidence_pct,
    squad_count,
    purse,
    row_number() over (order by is_claimed desc, score desc, confidence_pct desc, balance desc, purse desc, team_id asc),
    jsonb_build_array(
      'Batting ' || batting || ' (20% weight)',
      'Bowling ' || bowling || ' (20% weight)',
      'Recent form ' || recent_form || ' (20% weight, ' || recent_data_count || '/' || squad_count || ' with 2025/26 match data)',
      'Balance ' || balance || ' (25% weight)',
      'Depth ' || depth || ' (10% weight)',
      'Value ' || value_score || ' (5% weight)',
      'Data confidence ' || confidence_pct || '% (missing stats use neutral prior 50, not 0)'
    ) || case when under_min_squad then jsonb_build_array('Warning: ' || min_squad_warning) else '[]'::jsonb end
  from scored;
end;
$$;

-- ============================================================================
-- 6. CREATE ROOM (presets, timer options 10/15/20/30/45, room name, random sets)
-- ============================================================================
drop function if exists public.create_room(text, boolean, text, jsonb);

create or replace function public.create_room(
  p_mode text default 'replay_2027',
  p_is_private boolean default true,
  p_host_name text default null,
  p_rules jsonb default null,
  p_room_name text default 'Auction Room',
  p_preset text default 'custom'
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_rl text;
  v_code text;
  v_room_id uuid;
  v_seed text;
  v_built jsonb;
  v_player_ids bigint[];
  v_sets jsonb;
  v_team text;
  v_host_name text;
  v_room_name text;
  v_purse integer := 12000;
  v_min_squad integer := 18;
  v_max_squad integer := 25;
  v_max_overseas integer := 8;
  v_retentions integer := 0;
  v_min_base integer := 30;
  v_timer_sec integer := 15;
  v_extend_sec integer := 5;
  v_i100 integer := 5;
  v_i200 integer := 10;
  v_i500 integer := 20;
  v_iover integer := 25;
  v_is_custom boolean := true;
  v_label text := 'Custom rules (not official IPL rules)';
  v_teams text[] := array['CSK','DC','GT','KKR','LSG','MI','PBKS','RR','RCB','SRH'];
  v_team_purse integer;
  v_pool_type text;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  v_rl := public.check_rate_limit(v_uid, 'create_room', 2000, 10);
  if v_rl is not null then
    return jsonb_build_object('error', v_rl);
  end if;

  if p_mode not in ('replay_2027', 'mega') then
    return jsonb_build_object('error', 'Invalid auction mode.');
  end if;

  v_room_name := public.normalize_text(coalesce(p_room_name, 'Auction Room'));
  if char_length(v_room_name) < 3 or char_length(v_room_name) > 30 then
    return jsonb_build_object('error', 'Lobby name must be 3 to 30 characters.');
  end if;
  if public.has_profanity(v_room_name) then
    return jsonb_build_object('error', 'Please choose a respectful lobby name.');
  end if;

  v_host_name := public.get_display_name(v_uid);
  if v_host_name = 'Player' and p_host_name is not null and public.normalize_text(p_host_name) <> '' then
    if public.validate_display_name(p_host_name) is null then
      v_host_name := public.normalize_text(p_host_name);
    end if;
  end if;

  -- Configurable timer applies to both modes (10, 15, 20, 30, 45)
  if p_rules is not null and jsonb_typeof(p_rules) = 'object' and p_rules ? 'timerSec' then
    v_timer_sec := coalesce((p_rules->>'timerSec')::integer, 15);
  end if;
  if p_rules is not null and jsonb_typeof(p_rules) = 'object' and p_rules ? 'extendSec' then
    v_extend_sec := coalesce((p_rules->>'extendSec')::integer, 5);
  end if;

  -- Apply host presets for Mega mode
  if p_mode = 'mega' and p_preset = 'fast' then
    v_purse := 10000; v_min_squad := 15; v_max_squad := 20; v_max_overseas := 8;
    v_timer_sec := 10; v_extend_sec := 3;
    v_i100 := 10; v_i200 := 20; v_i500 := 25; v_iover := 50;
  elsif p_mode = 'mega' and p_preset = 'big_purse' then
    v_purse := 20000; v_min_squad := 18; v_max_squad := 25; v_max_overseas := 10;
    v_timer_sec := 20; v_extend_sec := 5;
    v_i100 := 10; v_i200 := 20; v_i500 := 50; v_iover := 50;
  end if;

  if p_mode = 'replay_2027' then
    v_purse := 13000;
    v_min_squad := 18;
    v_max_squad := 25;
    v_max_overseas := 8;
    v_retentions := 0;
    v_min_base := 30;
    v_is_custom := false;
    v_label := 'IPL 2027 pre-auction (295 pool + 181 retained)';
    v_pool_type := 'replay_2027';
  else
    if p_rules is not null and jsonb_typeof(p_rules) = 'object' then
      v_purse := coalesce((p_rules->>'purse')::integer, v_purse);
      v_min_squad := coalesce((p_rules->>'minSquad')::integer, v_min_squad);
      v_max_squad := coalesce((p_rules->>'maxSquad')::integer, v_max_squad);
      v_max_overseas := coalesce((p_rules->>'maxOverseas')::integer, v_max_overseas);
      v_retentions := coalesce((p_rules->>'retentions')::integer, v_retentions);
      v_min_base := coalesce((p_rules->>'minBase')::integer, v_min_base);
      if p_rules ? 'increments' and jsonb_typeof(p_rules->'increments') = 'object' then
        v_i100 := coalesce((p_rules->'increments'->>'under100')::integer, v_i100);
        v_i200 := coalesce((p_rules->'increments'->>'under200')::integer, v_i200);
        v_i500 := coalesce((p_rules->'increments'->>'under500')::integer, v_i500);
        v_iover := coalesce((p_rules->'increments'->>'over500')::integer, v_iover);
      end if;
    end if;

    -- Use real Mega pool if loaded, otherwise fall back cleanly to legacy mega pool
    if exists (select 1 from public.players where pool_type = 'mega_real') then
      v_pool_type := 'mega_real';
    else
      v_pool_type := 'mega';
    end if;
  end if;

  if v_timer_sec not in (10, 15, 20, 30, 45) then
    return jsonb_build_object('error', 'Timer per lot must be 10, 15, 20, 30, or 45 seconds.');
  end if;
  if v_extend_sec < 0 or v_extend_sec > 15 then
    return jsonb_build_object('error', 'Anti-sniping extension must be 0 to 15 seconds.');
  end if;
  if v_purse < 1000 or v_purse > 50000 then
    return jsonb_build_object('error', 'Purse must be between ₹10 Cr and ₹500 Cr.');
  end if;
  if v_min_squad < 1 or v_min_squad > 30 or v_max_squad < 2 or v_max_squad > 35 or v_min_squad > v_max_squad then
    return jsonb_build_object('error', 'Invalid squad size limits.');
  end if;
  if v_max_overseas < 0 or v_max_overseas > v_max_squad then
    return jsonb_build_object('error', 'Overseas limit must be between 0 and max squad size.');
  end if;
  if v_retentions < 0 or v_retentions > least(10, v_max_squad) then
    return jsonb_build_object('error', 'Retentions must be 0 to 10 (and <= max squad).');
  end if;
  if v_min_base < 5 or v_min_base > 500 then
    return jsonb_build_object('error', 'Minimum base reserve must be between ₹5 L and ₹5 Cr.');
  end if;
  if v_i100 < 1 or v_i100 > 200 or v_i200 < 1 or v_i200 > 200 or v_i500 < 1 or v_i500 > 200 or v_iover < 1 or v_iover > 200 then
    return jsonb_build_object('error', 'Bid increments must be between ₹1 L and ₹2 Cr.');
  end if;

  -- Fresh per-room random seed (built-in gen_random_uuid, no pgcrypto required)
  v_seed := replace(gen_random_uuid()::text, '-', '');
  v_built := public.build_room_sets(v_pool_type, v_seed);
  v_player_ids := array(select jsonb_array_elements_text(v_built->'playerIds')::bigint);
  v_sets := v_built->'sets';

  if coalesce(array_length(v_player_ids, 1), 0) = 0 then
    return jsonb_build_object('error', 'Player pool is empty. Run migrations 0003 and 0005.');
  end if;

  loop
    v_code := lpad(floor(random() * 900000 + 100000)::text, 6, '0');
    exit when not exists (select 1 from public.rooms where code = v_code);
  end loop;

  insert into public.rooms (
    code, room_name, host_id, host_name, mode, is_private, purse_limit,
    min_squad, max_squad, max_overseas, retentions, min_base,
    timer_ms, extend_ms, inc_under_100, inc_under_200, inc_under_500, inc_over_500,
    is_custom_rules, rules_label, player_ids, player_sets, random_seed,
    opted_out_teams, is_paused, bid_seq, last_activity_at
  )
  values (
    v_code, v_room_name, v_uid, v_host_name, p_mode, p_is_private, v_purse,
    v_min_squad, v_max_squad, v_max_overseas, v_retentions, v_min_base,
    v_timer_sec * 1000, v_extend_sec * 1000, v_i100, v_i200, v_i500, v_iover,
    v_is_custom, v_label, v_player_ids, v_sets, v_seed,
    '{}', false, 1, now()
  )
  returning id into v_room_id;

  foreach v_team in array v_teams loop
    if p_mode = 'replay_2027' then
      v_team_purse := case v_team
        when 'CSK' then 3405
        when 'DC' then 3950
        when 'GT' then 905
        when 'KKR' then 4165
        when 'LSG' then 5085
        when 'MI' then 3025
        when 'PBKS' then 2460
        when 'RR' then 2705
        when 'RCB' then 1415
        when 'SRH' then 4015
        else v_purse
      end;
    else
      v_team_purse := v_purse;
    end if;

    insert into public.room_teams (room_id, team_id, purse, is_ready)
    values (v_room_id, v_team, v_team_purse, false);
  end loop;

  if p_mode = 'replay_2027' and exists (select 1 from public.ipl2027_retained limit 1) then
    insert into public.squad_players (room_id, team_id, player_id, price, lot_index, is_retained)
    select v_room_id, r.team_id, r.player_id, r.retention_price_l, -1, true
    from public.ipl2027_retained r;
  end if;

  insert into public.room_members (room_id, user_id, role, kicked)
  values (v_room_id, v_uid, 'player', false)
  on conflict (room_id, user_id) do update set role = 'player', kicked = false, last_seen_at = now();

  perform public.append_system_message(v_room_id, v_code, 'join', v_host_name || ' created "' || v_room_name || '".', null);

  return jsonb_build_object('error', null, 'code', v_code, 'room_id', v_room_id);
end;
$$;

-- ============================================================================
-- 7. LIST PUBLIC WAITING ROOMS & QUICK PLAY (with roomName & timerSec)
-- ============================================================================
create or replace function public.list_public_rooms()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(row_to_json(sub)::jsonb), '[]'::jsonb)
  from (
    select
      r.code,
      r.room_name as "roomName",
      r.mode,
      r.host_name as "hostName",
      count(rt.id) filter (where rt.owner_id is null)::integer as free,
      count(rt.id) filter (where rt.owner_id is not null)::integer as taken,
      count(rt.id)::integer as total,
      (r.timer_ms / 1000)::integer as "timerSec",
      r.is_custom_rules as "isCustom",
      r.created_at as "createdAt"
    from public.rooms r
    join public.room_teams rt on rt.room_id = r.id
    where r.is_private = false
      and r.status = 'waiting'
    group by r.id
    having count(rt.id) filter (where rt.owner_id is null) > 0
    order by count(rt.id) filter (where rt.owner_id is not null) desc, r.created_at asc, r.code asc
    limit 30
  ) sub;
$$;

create or replace function public.quick_play(
  p_mode text default 'replay_2027',
  p_host_name text default null
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_code text;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;
  if p_mode not in ('replay_2027', 'mega') then
    return jsonb_build_object('error', 'Invalid auction mode.');
  end if;

  select r.code into v_code
  from public.rooms r
  join public.room_teams rt on rt.room_id = r.id
  where r.is_private = false
    and r.status = 'waiting'
    and r.mode = p_mode
    and not exists (
      select 1 from public.room_members rm
      where rm.room_id = r.id and rm.user_id = v_uid and rm.kicked = true
    )
  group by r.id
  having count(rt.id) filter (where rt.owner_id is null) > 0
  order by count(rt.id) filter (where rt.owner_id is not null) desc, r.created_at asc, r.code asc
  limit 1;

  if v_code is not null then
    return jsonb_build_object('error', null, 'code', v_code, 'joinedExisting', true);
  end if;

  return public.create_room(
    p_mode, false, p_host_name, null,
    case when p_mode = 'replay_2027' then 'IPL 2027 Quick Play' else 'Mega Quick Play' end,
    'classic'
  );
end;
$$;

-- ============================================================================
-- 8. JOIN / LEAVE / PICK / READY / KICK / TRANSFER HOST
-- ============================================================================
drop function if exists public.join_room(text);

create or replace function public.join_room(
  p_code text,
  p_as_spectator boolean default false
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_existing public.room_members%rowtype;
  v_is_owner boolean;
  v_free integer;
  v_role text;
  v_name text;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;
  if trim(coalesce(p_code, '')) !~ '^[0-9]{6}$' then
    return jsonb_build_object('error', 'Enter a valid 6-digit room code.');
  end if;

  select * into v_room from public.rooms where code = trim(p_code);
  if not found then
    return jsonb_build_object('error', 'No room found with that code. Check the 6-digit code and try again.');
  end if;

  select * into v_existing from public.room_members where room_id = v_room.id and user_id = v_uid;
  if found and v_existing.kicked then
    return jsonb_build_object('error', 'You were removed from this room by the host and cannot rejoin.', 'kicked', true);
  end if;

  v_is_owner := v_room.host_id = v_uid or exists (
    select 1 from public.room_teams where room_id = v_room.id and owner_id = v_uid
  );

  if v_is_owner then
    update public.room_members set last_seen_at = now() where room_id = v_room.id and user_id = v_uid;
    return jsonb_build_object('error', null, 'code', v_room.code, 'room_id', v_room.id);
  end if;

  if p_as_spectator then
    v_role := 'spectator';
  elsif v_room.status = 'live' then
    return jsonb_build_object('error', 'This auction has already started. Join as a spectator or ask the host.');
  elsif v_room.status = 'done' then
    return jsonb_build_object('error', 'This auction has already ended.');
  else
    select count(*) into v_free from public.room_teams where room_id = v_room.id and owner_id is null;
    if v_free <= 0 then
      return jsonb_build_object('error', 'This room is full (all 10 franchises are taken). Join as a spectator instead.');
    end if;
    v_role := 'player';
  end if;

  v_name := public.get_display_name(v_uid);
  if v_existing.user_id is null then
    insert into public.room_members (room_id, user_id, role, kicked)
    values (v_room.id, v_uid, v_role, false);
    perform public.append_system_message(
      v_room.id, v_room.code, 'join',
      v_name || case when v_role = 'spectator' then ' joined as a spectator.' else ' joined the lobby.' end,
      jsonb_build_object('userId', v_uid, 'role', v_role)
    );
  else
    update public.room_members set role = v_role, last_seen_at = now()
    where room_id = v_room.id and user_id = v_uid;
  end if;

  return jsonb_build_object('error', null, 'code', v_room.code, 'room_id', v_room.id, 'role', v_role);
end;
$$;

create or replace function public.leave_room(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_name text := public.get_display_name(v_uid);
  v_next_host uuid;
  v_next_host_name text;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found then
    return jsonb_build_object('error', null);
  end if;

  if v_room.status = 'waiting' then
    update public.room_teams set owner_id = null, is_ready = false
    where room_id = v_room.id and owner_id = v_uid;
    delete from public.room_members where room_id = v_room.id and user_id = v_uid;
  else
    update public.room_members set last_seen_at = now() where room_id = v_room.id and user_id = v_uid;
  end if;

  perform public.append_system_message(v_room.id, v_room.code, 'leave', v_name || ' left the room.', null);

  if v_room.host_id = v_uid then
    select rt.owner_id into v_next_host
    from public.room_teams rt
    where rt.room_id = v_room.id and rt.owner_id is not null and rt.owner_id <> v_uid
    order by rt.team_id asc limit 1;

    if v_next_host is null then
      select rm.user_id into v_next_host
      from public.room_members rm
      where rm.room_id = v_room.id and rm.kicked = false and rm.role = 'player' and rm.user_id <> v_uid
      order by rm.joined_at asc limit 1;
    end if;

    if v_next_host is not null then
      v_next_host_name := public.get_display_name(v_next_host);
      update public.rooms
      set host_id = v_next_host, host_name = v_next_host_name, bid_seq = bid_seq + 1, updated_at = now()
      where id = v_room.id;
      perform public.append_system_message(v_room.id, v_room.code, 'host', 'Host transferred to ' || v_next_host_name || '.', null);
    end if;
  end if;

  return jsonb_build_object('error', null);
end;
$$;

create or replace function public.pick_team(p_code text, p_team_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_team public.room_teams%rowtype;
  v_member public.room_members%rowtype;
  v_prev_team text;
  v_name text := public.get_display_name(v_uid);
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found then
    return jsonb_build_object('error', 'No room found with that code.');
  end if;
  if v_room.status <> 'waiting' then
    return jsonb_build_object('error', 'Cannot change franchises once the auction starts.');
  end if;

  select * into v_member from public.room_members where room_id = v_room.id and user_id = v_uid;
  if found and v_member.kicked then
    return jsonb_build_object('error', 'You were removed from this room by the host.');
  end if;
  if found and v_member.role = 'spectator' then
    return jsonb_build_object('error', 'Spectators cannot pick a franchise.');
  end if;

  select * into v_team from public.room_teams
  where room_id = v_room.id and team_id = upper(trim(p_team_id)) for update;
  if not found then
    return jsonb_build_object('error', 'Invalid franchise.');
  end if;
  if v_team.owner_id is not null and v_team.owner_id <> v_uid then
    return jsonb_build_object('error', 'That franchise is already taken.');
  end if;

  select team_id into v_prev_team from public.room_teams
  where room_id = v_room.id and owner_id = v_uid and team_id <> v_team.team_id;

  update public.room_teams
  set owner_id = null, is_ready = false
  where room_id = v_room.id and owner_id = v_uid and team_id <> v_team.team_id;

  update public.room_teams
  set owner_id = v_uid, is_ready = false
  where id = v_team.id;

  insert into public.room_members (room_id, user_id, role, kicked)
  values (v_room.id, v_uid, 'player', false)
  on conflict (room_id, user_id) do update set role = 'player', kicked = false, last_seen_at = now();

  update public.rooms set bid_seq = bid_seq + 1, updated_at = now() where id = v_room.id;

  perform public.append_system_message(
    v_room.id, v_room.code, 'pick',
    case
      when v_prev_team is not null then v_name || ' switched from ' || v_prev_team || ' to ' || v_team.team_id || '.'
      else v_name || ' picked ' || v_team.team_id || '.'
    end,
    jsonb_build_object('teamId', v_team.team_id)
  );

  return jsonb_build_object('error', null, 'mine', v_team.team_id);
end;
$$;

create or replace function public.set_ready(p_code text, p_ready boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_team public.room_teams%rowtype;
  v_name text := public.get_display_name(v_uid);
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.status <> 'waiting' then
    return jsonb_build_object('error', 'Ready status can only change in the waiting room.');
  end if;

  select * into v_team from public.room_teams
  where room_id = v_room.id and owner_id = v_uid for update;
  if not found then
    return jsonb_build_object('error', 'Pick a franchise first.');
  end if;

  update public.room_teams set is_ready = p_ready where id = v_team.id;
  update public.rooms set bid_seq = bid_seq + 1, updated_at = now() where id = v_room.id;

  perform public.append_system_message(
    v_room.id, v_room.code, 'ready',
    v_name || ' (' || v_team.team_id || ') is ' || case when p_ready then 'ready.' else 'not ready.' end,
    jsonb_build_object('teamId', v_team.team_id, 'ready', p_ready)
  );

  return jsonb_build_object('error', null, 'ready', p_ready);
end;
$$;

create or replace function public.kick_member(
  p_code text,
  p_target_user_id uuid,
  p_confirm_leader boolean default false
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_team public.room_teams%rowtype;
  v_target_name text := public.get_display_name(p_target_user_id);
  v_was_leader boolean := false;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid then
    return jsonb_build_object('error', 'Only the host can kick members.');
  end if;
  if p_target_user_id = v_uid then
    return jsonb_build_object('error', 'You cannot kick yourself.');
  end if;

  select * into v_team from public.room_teams
  where room_id = v_room.id and owner_id = p_target_user_id for update;

  v_was_leader := (v_room.status = 'live' and v_team.team_id is not null and v_room.leader_team = v_team.team_id);
  if v_was_leader and not p_confirm_leader then
    return jsonb_build_object(
      'error', v_target_name || ' (' || v_team.team_id || ') is currently leading the bid. Confirm kick to proceed.',
      'requiresConfirm', true
    );
  end if;

  if v_team.id is not null then
    update public.room_teams set owner_id = null, is_ready = false where id = v_team.id;
  end if;

  insert into public.room_members (room_id, user_id, role, kicked, kicked_reason)
  values (v_room.id, p_target_user_id, 'player', true, 'Removed by host')
  on conflict (room_id, user_id) do update set kicked = true, kicked_reason = 'Removed by host';

  if v_was_leader then
    update public.rooms
    set current_bid = 0, leader_team = null, bid_seq = bid_seq + 1, updated_at = now()
    where id = v_room.id;
  else
    update public.rooms set bid_seq = bid_seq + 1, updated_at = now() where id = v_room.id;
  end if;

  perform public.append_system_message(
    v_room.id, v_room.code, 'kick',
    v_target_name || case when v_team.team_id is not null then ' (' || v_team.team_id || ')' else '' end || ' was removed by the host.',
    jsonb_build_object('userId', p_target_user_id)
  );

  return jsonb_build_object('error', null);
end;
$$;

create or replace function public.transfer_host(
  p_code text,
  p_target_user_id uuid
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_target_name text := public.get_display_name(p_target_user_id);
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid then
    return jsonb_build_object('error', 'Only the host can transfer host.');
  end if;
  if p_target_user_id = v_uid then
    return jsonb_build_object('error', 'You are already the host.');
  end if;
  if not exists (
    select 1 from public.room_members rm
    where rm.room_id = v_room.id and rm.user_id = p_target_user_id and rm.kicked = false and rm.role = 'player'
  ) and not exists (
    select 1 from public.room_teams rt
    where rt.room_id = v_room.id and rt.owner_id = p_target_user_id
  ) then
    return jsonb_build_object('error', 'Choose an active player in this room.');
  end if;

  update public.rooms
  set host_id = p_target_user_id, host_name = v_target_name, bid_seq = bid_seq + 1, updated_at = now()
  where id = v_room.id;

  perform public.append_system_message(
    v_room.id, v_room.code, 'host',
    'Host transferred to ' || v_target_name || '.',
    jsonb_build_object('userId', p_target_user_id)
  );

  return jsonb_build_object('error', null);
end;
$$;

-- ============================================================================
-- 9. START / PAUSE / RESUME / SKIP / END / REMATCH
-- ============================================================================
create or replace function public.start_auction(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_taken integer;
  v_unready integer;
  v_first_player public.players%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid or v_room.status <> 'waiting' then
    return jsonb_build_object('error', 'Only the host can start the auction.');
  end if;

  select count(*), count(*) filter (where is_ready = false)
  into v_taken, v_unready
  from public.room_teams
  where room_id = v_room.id and owner_id is not null;

  if v_taken < 2 then
    return jsonb_build_object('error', 'At least 2 franchises must be taken to start.');
  end if;
  if v_unready > 0 then
    return jsonb_build_object('error', 'Every seated player must be ready before starting.');
  end if;

  update public.rooms
  set
    status = 'live',
    is_paused = false,
    paused_remaining_ms = null,
    current_lot = 0,
    current_bid = 0,
    leader_team = null,
    opted_out_teams = '{}',
    lot_ends_at = now() + (v_room.timer_ms || ' milliseconds')::interval,
    last_event = 'Auction started!',
    bid_seq = bid_seq + 1,
    updated_at = now(),
    last_activity_at = now()
  where id = v_room.id;

  perform public.append_system_message(v_room.id, v_room.code, 'start', 'Auction started!', null);

  select * into v_first_player from public.players where id = v_room.player_ids[1];
  if found then
    perform public.append_system_message(
      v_room.id, v_room.code, 'intro',
      'Lot 1: ' || v_first_player.name || ' (' || v_first_player.role || ', base ' || public.format_money(v_first_player.base_price) || ')',
      jsonb_build_object('lot', 0, 'playerId', v_first_player.id, 'playerName', v_first_player.name)
    );
  end if;

  return jsonb_build_object('error', null);
end;
$$;

create or replace function public.pause_auction(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_rem integer;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid or v_room.status <> 'live' then
    return jsonb_build_object('error', 'Only the host can pause a live auction.');
  end if;
  if v_room.is_paused then
    return jsonb_build_object('error', null);
  end if;

  v_rem := greatest(1000, floor(extract(epoch from (coalesce(v_room.lot_ends_at, now()) - now())) * 1000)::integer);
  update public.rooms
  set is_paused = true, paused_remaining_ms = v_rem, lot_ends_at = null, bid_seq = bid_seq + 1, updated_at = now()
  where id = v_room.id;

  perform public.append_system_message(v_room.id, v_room.code, 'pause', 'Auction paused by host.', null);
  return jsonb_build_object('error', null);
end;
$$;

create or replace function public.resume_auction(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_rem integer;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid or v_room.status <> 'live' then
    return jsonb_build_object('error', 'Only the host can resume the auction.');
  end if;
  if not v_room.is_paused then
    return jsonb_build_object('error', null);
  end if;

  v_rem := greatest(2000, coalesce(v_room.paused_remaining_ms, v_room.timer_ms));
  update public.rooms
  set is_paused = false, paused_remaining_ms = null,
      lot_ends_at = now() + (v_rem || ' milliseconds')::interval,
      bid_seq = bid_seq + 1, updated_at = now()
  where id = v_room.id;

  perform public.append_system_message(v_room.id, v_room.code, 'resume', 'Auction resumed by host.', null);
  return jsonb_build_object('error', null);
end;
$$;

create or replace function public.skip_lot(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid or v_room.status <> 'live' then
    return jsonb_build_object('error', 'Only the host can skip a lot.');
  end if;

  return public.close_current_lot_internal(v_room, 'skip');
end;
$$;

create or replace function public.end_auction(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid or v_room.status <> 'live' then
    return jsonb_build_object('error', 'Only the host can end the auction.');
  end if;

  update public.rooms
  set status = 'done', is_paused = false, paused_remaining_ms = null, lot_ends_at = null,
      last_event = 'Auction ended by host', bid_seq = bid_seq + 1, updated_at = now()
  where id = v_room.id;

  perform public.compute_room_results(v_room.id);
  perform public.append_system_message(v_room.id, v_room.code, 'finished', 'Auction finished (ended by host).', null);

  return jsonb_build_object('error', null);
end;
$$;

create or replace function public.rematch_room(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_old public.rooms%rowtype;
  v_res jsonb;
  v_new_code text;
  v_new_id uuid;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  select * into v_old from public.rooms where code = trim(p_code) for update;
  if not found or v_old.host_id <> v_uid or v_old.status <> 'done' then
    return jsonb_build_object('error', 'Only the host can start a rematch after the auction finishes.');
  end if;
  if v_old.rematch_code is not null then
    return jsonb_build_object('error', null, 'code', v_old.rematch_code, 'rematchCode', v_old.rematch_code);
  end if;

  v_res := public.create_room(
    v_old.mode,
    v_old.is_private,
    v_old.host_name,
    jsonb_build_object(
      'purse', v_old.purse_limit,
      'minSquad', v_old.min_squad,
      'maxSquad', v_old.max_squad,
      'maxOverseas', v_old.max_overseas,
      'retentions', v_old.retentions,
      'minBase', v_old.min_base,
      'timerSec', (v_old.timer_ms / 1000)::integer,
      'extendSec', (v_old.extend_ms / 1000)::integer,
      'increments', jsonb_build_object(
        'under100', v_old.inc_under_100,
        'under200', v_old.inc_under_200,
        'under500', v_old.inc_under_500,
        'over500', v_old.inc_over_500
      )
    ),
    left(v_old.room_name || ' Rematch', 30),
    'custom'
  );
  if (v_res->>'error') is not null then
    return v_res;
  end if;

  v_new_code := v_res->>'code';
  v_new_id := (v_res->>'room_id')::uuid;

  update public.rooms set rematch_from_code = v_old.code where id = v_new_id;
  update public.rooms set rematch_code = v_new_code, bid_seq = bid_seq + 1, updated_at = now() where id = v_old.id;

  -- Invite existing non-kicked members into the new rematch room
  insert into public.room_members (room_id, user_id, role, kicked)
  select v_new_id, rm.user_id, rm.role, false
  from public.room_members rm
  where rm.room_id = v_old.id and rm.kicked = false
  on conflict (room_id, user_id) do nothing;

  perform public.append_system_message(v_old.id, v_old.code, 'rematch', 'Rematch created: Room ' || v_new_code || '!', jsonb_build_object('rematchCode', v_new_code));

  return jsonb_build_object('error', null, 'code', v_new_code, 'rematchCode', v_new_code);
end;
$$;

-- ============================================================================
-- 10. PLACE BID, NOT INTERESTED, FINALIZE & AUTO-CLOSE FALLBACK
-- ============================================================================
create or replace function public.place_bid(p_code text, p_amount integer)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_rl text;
  v_room public.rooms%rowtype;
  v_team public.room_teams%rowtype;
  v_player public.players%rowtype;
  v_now timestamptz := now();
  v_expected integer;
  v_inelig text;
  v_new_ends_at timestamptz;
  v_name text := public.get_display_name(v_uid);
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  v_rl := public.check_rate_limit(v_uid, 'bid', 250, 120);
  if v_rl is not null then
    return jsonb_build_object('error', v_rl);
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found then
    return jsonb_build_object('error', 'Room not found.');
  end if;
  if public.is_kicked_from_room(v_room.id) then
    return jsonb_build_object('error', 'You were removed from this room.');
  end if;
  if v_room.is_paused then
    return jsonb_build_object('error', 'Auction is paused.');
  end if;
  if v_room.status <> 'live' or v_room.lot_ends_at is null or v_now >= v_room.lot_ends_at then
    return jsonb_build_object('error', 'Bidding is closed.');
  end if;

  select * into v_team from public.room_teams
  where room_id = v_room.id and owner_id = v_uid for update;
  if not found then
    return jsonb_build_object('error', 'Pick a franchise first.');
  end if;
  if v_team.team_id = any(v_room.opted_out_teams) then
    return jsonb_build_object('error', 'You marked Not interested for this player.');
  end if;
  if v_room.leader_team = v_team.team_id then
    return jsonb_build_object('error', 'You already hold the highest bid.');
  end if;

  select * into v_player from public.players
  where id = v_room.player_ids[v_room.current_lot + 1];
  if not found then
    return jsonb_build_object('error', 'No active player lot.');
  end if;

  v_expected := public.next_bid_amount_custom(
    v_room.leader_team, v_room.current_bid, v_player.base_price,
    v_room.inc_under_100, v_room.inc_under_200, v_room.inc_under_500, v_room.inc_over_500
  );
  if p_amount <> v_expected then
    return jsonb_build_object('error', 'The price moved. Bid again.', 'expected', v_expected);
  end if;

  v_inelig := public.team_ineligible_reason(v_room, v_team, v_player);
  if v_inelig is not null then
    return jsonb_build_object('error', v_inelig);
  end if;

  if v_room.extend_ms > 0 and (extract(epoch from (v_room.lot_ends_at - v_now)) * 1000) < v_room.extend_ms then
    v_new_ends_at := v_now + (v_room.extend_ms || ' milliseconds')::interval;
  else
    v_new_ends_at := v_room.lot_ends_at;
  end if;

  insert into public.bids (room_id, lot_index, player_id, team_id, user_id, amount)
  values (v_room.id, v_room.current_lot, v_player.id, v_team.team_id, v_uid, p_amount);

  update public.rooms
  set
    current_bid = p_amount,
    leader_team = v_team.team_id,
    lot_ends_at = v_new_ends_at,
    bid_seq = bid_seq + 1,
    last_activity_at = v_now,
    updated_at = v_now
  where id = v_room.id;

  -- Collapse rapid consecutive bid spam into latest bid system message for this lot
  perform public.append_system_message(
    v_room.id, v_room.code, 'bid',
    v_team.team_id || ' (' || v_name || ') bids ' || public.format_money(p_amount) || ' on ' || v_player.name,
    jsonb_build_object('lot', v_room.current_lot, 'teamId', v_team.team_id, 'amount', p_amount),
    v_room.current_lot
  );

  return jsonb_build_object(
    'error', null,
    'bid', p_amount,
    'leader', v_team.team_id,
    'lotEndsAt', v_new_ends_at,
    'serverNow', v_now
  );
end;
$$;

create or replace function public.mark_not_interested(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_team public.room_teams%rowtype;
  v_other public.room_teams%rowtype;
  v_player public.players%rowtype;
  v_opted text[];
  v_active_remaining integer := 0;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.status <> 'live' or v_room.is_paused then
    return jsonb_build_object('error', 'Lot is not currently open.');
  end if;

  select * into v_team from public.room_teams
  where room_id = v_room.id and owner_id = v_uid;
  if not found then
    return jsonb_build_object('error', 'Pick a franchise first.');
  end if;
  if v_room.leader_team = v_team.team_id then
    return jsonb_build_object('error', 'The current highest bidder cannot mark Not interested.');
  end if;
  if v_team.team_id = any(v_room.opted_out_teams) then
    return jsonb_build_object('error', null);
  end if;

  v_opted := array_append(v_room.opted_out_teams, v_team.team_id);
  update public.rooms
  set opted_out_teams = v_opted, bid_seq = bid_seq + 1, updated_at = now(), last_activity_at = now()
  where id = v_room.id
  returning * into v_room;

  select * into v_player from public.players where id = v_room.player_ids[v_room.current_lot + 1];

  -- Count seated teams (excluding leader) that are NOT opted out AND still eligible to bid
  for v_other in
    select * from public.room_teams
    where room_id = v_room.id and owner_id is not null
  loop
    if v_room.leader_team is not null and v_other.team_id = v_room.leader_team then
      continue;
    end if;
    if v_other.team_id = any(v_room.opted_out_teams) then
      continue;
    end if;
    if v_player.id is not null and public.team_ineligible_reason(v_room, v_other, v_player) is null then
      v_active_remaining := v_active_remaining + 1;
    end if;
  end loop;

  if v_active_remaining = 0 then
    if v_room.leader_team is not null then
      -- Everyone else opted out or ineligible -> leader wins immediately!
      return public.close_current_lot_internal(v_room, 'timer');
    else
      -- Nobody bid and everyone opted out or ineligible -> skip immediately as UNSOLD!
      return public.close_current_lot_internal(v_room, 'all_out');
    end if;
  end if;

  return jsonb_build_object('error', null, 'optedOut', v_opted, 'closed', false);
end;
$$;

create or replace function public.finalize_lot(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_now timestamptz := now();
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found then
    return jsonb_build_object('error', 'Room not found.');
  end if;
  if not public.is_room_participant(v_room.id) then
    return jsonb_build_object('error', 'Not authorized.');
  end if;
  if v_room.status <> 'live' then
    return jsonb_build_object('error', null, 'status', v_room.status);
  end if;
  if v_room.is_paused then
    return jsonb_build_object('error', null, 'status', 'paused');
  end if;
  if v_room.lot_ends_at is null or v_now < v_room.lot_ends_at then
    return jsonb_build_object('error', null, 'status', 'still_open', 'serverNow', v_now);
  end if;

  return public.close_current_lot_internal(v_room, 'timer');
end;
$$;

-- Server-side fallback callable by pg_cron or scheduled function so lots never hang even if all browsers close
create or replace function public.auto_close_expired_lots()
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_room public.rooms%rowtype;
  v_count integer := 0;
begin
  for v_room in
    select * from public.rooms
    where status = 'live'
      and is_paused = false
      and lot_ends_at is not null
      and lot_ends_at <= now()
    for update skip locked
  loop
    perform public.close_current_lot_internal(v_room, 'timer');
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- ============================================================================
-- 11. LIVE CHAT, REACTIONS, BID HISTORY & SALES LOG
-- ============================================================================
create or replace function public.send_chat_message(
  p_code text,
  p_text text
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_rl text;
  v_clean text := public.normalize_text(p_text);
  v_name text := public.get_display_name(v_uid);
  v_msg public.room_messages%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code);
  if not found then
    return jsonb_build_object('error', 'Room not found.');
  end if;
  if not public.is_room_participant(v_room.id) then
    return jsonb_build_object('error', 'Not authorized to chat in this room.');
  end if;

  v_rl := public.check_rate_limit(v_uid, 'chat', 1500, 40);
  if v_rl is not null then
    return jsonb_build_object('error', v_rl);
  end if;

  if v_clean = '' then
    return jsonb_build_object('error', 'Message cannot be empty.');
  end if;
  if char_length(v_clean) > 200 then
    return jsonb_build_object('error', 'Message cannot exceed 200 characters.');
  end if;
  if public.has_profanity(v_clean) then
    return jsonb_build_object('error', 'Message blocked by profanity filter.');
  end if;

  insert into public.room_messages (room_id, kind, user_id, sender_name, message_type, text)
  values (v_room.id, 'user', v_uid, v_name, 'chat', v_clean)
  returning * into v_msg;

  perform public.emit_room_event(v_room.code, 'chat_message', jsonb_build_object(
    'replaced', false,
    'message', jsonb_build_object(
      'id', v_msg.id, 'kind', v_msg.kind, 'userId', v_msg.user_id,
      'senderName', v_msg.sender_name, 'messageType', v_msg.message_type,
      'text', v_msg.text, 'meta', v_msg.meta, 'createdAt', v_msg.created_at
    )
  ));

  return jsonb_build_object('error', null, 'id', v_msg.id);
end;
$$;

create or replace function public.get_chat_messages(
  p_code text,
  p_limit integer default 100
) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_cap integer := greatest(1, least(100, coalesce(p_limit, 100)));
  v_msgs jsonb;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;
  select * into v_room from public.rooms where code = trim(p_code);
  if not found then
    return jsonb_build_object('error', 'Room not found.');
  end if;
  if not public.is_room_participant(v_room.id) and v_room.status <> 'waiting' then
    return jsonb_build_object('error', 'Not authorized.');
  end if;

  select coalesce(jsonb_agg(row_json order by id asc), '[]'::jsonb) into v_msgs
  from (
    select m.id, jsonb_build_object(
      'id', m.id, 'kind', m.kind, 'userId', m.user_id, 'senderName', m.sender_name,
      'messageType', m.message_type, 'text', m.text, 'meta', m.meta, 'createdAt', m.created_at
    ) as row_json
    from public.room_messages m
    where m.room_id = v_room.id
    order by m.id desc
    limit v_cap
  ) sub;

  return jsonb_build_object('error', null, 'messages', v_msgs);
end;
$$;

create or replace function public.get_lot_bids(p_code text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_room public.rooms%rowtype;
  v_bids jsonb;
begin
  select * into v_room from public.rooms where code = trim(p_code);
  if not found or not public.is_room_participant(v_room.id) then
    return jsonb_build_object('error', 'Not authorized.');
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', b.id, 'teamId', b.team_id, 'userId', b.user_id,
    'senderName', public.get_display_name(b.user_id), 'amount', b.amount, 'createdAt', b.created_at
  ) order by b.id desc), '[]'::jsonb) into v_bids
  from public.bids b
  where b.room_id = v_room.id and b.lot_index = v_room.current_lot;
  return jsonb_build_object('error', null, 'bids', v_bids);
end;
$$;

create or replace function public.get_sales_log(p_code text, p_team_id text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_room public.rooms%rowtype;
  v_log jsonb;
begin
  select * into v_room from public.rooms where code = trim(p_code);
  if not found or (v_room.status <> 'done' and not public.is_room_participant(v_room.id)) then
    return jsonb_build_object('error', 'Not authorized.');
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'lotIndex', sp.lot_index, 'playerId', p.id, 'playerName', p.name, 'role', p.role,
    'overseas', p.overseas, 'teamId', sp.team_id, 'price', sp.price, 'soldAt', sp.sold_at
  ) order by sp.sold_at desc), '[]'::jsonb) into v_log
  from public.squad_players sp
  join public.players p on p.id = sp.player_id
  where sp.room_id = v_room.id and sp.is_retained = false
    and (p_team_id is null or sp.team_id = upper(trim(p_team_id)));
  return jsonb_build_object('error', null, 'sales', v_log);
end;
$$;

-- ============================================================================
-- 12. GET ROOM STATE (full authoritative snapshot)
-- ============================================================================
create or replace function public.get_room_state(p_code text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_player jsonb;
  v_current_set jsonb;
  v_teams jsonb;
  v_members jsonb;
  v_spectators jsonb;
  v_lot_bids jsonb;
  v_sales_log jsonb;
  v_results jsonb;
  v_unclaimed_results jsonb;
  v_awards jsonb;
  v_mine text;
  v_my_ready boolean := false;
  v_my_role text := 'player';
  v_next integer := 0;
  v_kicked boolean := false;
  v_best_squad jsonb;
  v_best_bat jsonb;
  v_best_bowl jsonb;
  v_best_bal jsonb;
  v_costliest jsonb;
  v_bargain jsonb;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code);
  if not found then
    return jsonb_build_object('error', 'No room found with that code.');
  end if;

  v_kicked := public.is_kicked_from_room(v_room.id);
  if v_kicked then
    return jsonb_build_object('error', 'You were removed from this room by the host and cannot rejoin.', 'kicked', true);
  end if;

  if not public.is_room_participant(v_room.id) and v_room.status <> 'waiting' and v_room.status <> 'done' then
    return jsonb_build_object('error', 'Not authorized to view this room.');
  end if;

  select role into v_my_role from public.room_members where room_id = v_room.id and user_id = v_uid;
  v_my_role := coalesce(v_my_role, 'player');

  select team_id, is_ready into v_mine, v_my_ready from public.room_teams
  where room_id = v_room.id and owner_id = v_uid;

  if v_room.status = 'live' and v_room.current_lot < coalesce(array_length(v_room.player_ids, 1), 0) then
    select jsonb_build_object(
      'id', p.id, 'name', p.name, 'role', p.role, 'overseas', p.overseas,
      'nationality', p.nationality, 'capped', p.capped, 'age', p.age,
      'battingStyle', p.batting_style, 'bowlingStyle', p.bowling_style,
      'base', p.base_price, 'rating', p.rating, 'confidence', p.confidence,
      'stats', p.stats, 'verified', p.verified, 'photoUrl', p.photo_url,
      'sourceUrl', p.source_url, 'sourceDate', p.source_date
    ) into v_player
    from public.players p
    where p.id = v_room.player_ids[v_room.current_lot + 1];

    if v_player is not null then
      v_next := public.next_bid_amount_custom(
        v_room.leader_team, v_room.current_bid, (v_player->>'base')::integer,
        v_room.inc_under_100, v_room.inc_under_200, v_room.inc_under_500, v_room.inc_over_500
      );
    end if;

    select elem into v_current_set
    from jsonb_array_elements(coalesce(v_room.player_sets, '[]'::jsonb)) as elem
    where v_room.current_lot >= (elem->>'startIndex')::integer
      and v_room.current_lot < (elem->>'startIndex')::integer + (elem->>'count')::integer
    limit 1;
  end if;

  select jsonb_agg(
    jsonb_build_object(
      'id', rt.team_id, 'purse', rt.purse, 'taken', (rt.owner_id is not null),
      'isMine', (rt.owner_id = v_uid), 'ownerId', rt.owner_id,
      'ownerName', case when rt.owner_id is not null then public.get_display_name(rt.owner_id) else null end,
      'isReady', rt.is_ready,
      'optedOut', (rt.team_id = any(v_room.opted_out_teams)),
      'squad', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', p.id, 'name', p.name, 'role', p.role, 'overseas', p.overseas,
            'nationality', p.nationality, 'base', p.base_price, 'rating', p.rating,
            'confidence', p.confidence, 'stats', p.stats, 'price', sp.price, 'isRetained', sp.is_retained
          ) order by sp.is_retained desc, sp.sold_at asc, p.name asc
        )
        from public.squad_players sp
        join public.players p on p.id = sp.player_id
        where sp.room_id = v_room.id and sp.team_id = rt.team_id
      ), '[]'::jsonb)
    ) order by rt.team_id
  ) into v_teams
  from public.room_teams rt
  where rt.room_id = v_room.id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'userId', rm.user_id, 'displayName', public.get_display_name(rm.user_id),
    'role', rm.role,
    'teamId', (select rt.team_id from public.room_teams rt where rt.room_id = v_room.id and rt.owner_id = rm.user_id limit 1),
    'isReady', coalesce((select rt.is_ready from public.room_teams rt where rt.room_id = v_room.id and rt.owner_id = rm.user_id limit 1), false),
    'isHost', (rm.user_id = v_room.host_id)
  ) order by rm.joined_at asc), '[]'::jsonb) into v_members
  from public.room_members rm
  where rm.room_id = v_room.id and rm.kicked = false and rm.role = 'player';

  select coalesce(jsonb_agg(jsonb_build_object(
    'userId', rm.user_id, 'displayName', public.get_display_name(rm.user_id),
    'role', rm.role, 'teamId', null, 'isReady', false, 'isHost', false
  ) order by rm.joined_at asc), '[]'::jsonb) into v_spectators
  from public.room_members rm
  where rm.room_id = v_room.id and rm.kicked = false and rm.role = 'spectator';

  if v_room.status = 'live' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', b.id, 'teamId', b.team_id, 'userId', b.user_id,
      'senderName', public.get_display_name(b.user_id), 'amount', b.amount, 'createdAt', b.created_at
    ) order by b.id desc), '[]'::jsonb) into v_lot_bids
    from (select * from public.bids where room_id = v_room.id and lot_index = v_room.current_lot order by id desc limit 20) b;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'lotIndex', sp.lot_index, 'playerId', p.id, 'playerName', p.name, 'role', p.role,
    'overseas', p.overseas, 'teamId', sp.team_id, 'price', sp.price, 'soldAt', sp.sold_at
  ) order by sp.sold_at desc), '[]'::jsonb) into v_sales_log
  from (select * from public.squad_players where room_id = v_room.id and is_retained = false order by sold_at desc limit 60) sp
  join public.players p on p.id = sp.player_id;

  if v_room.status = 'done' then
    select coalesce(jsonb_agg(
      jsonb_build_object(
        'id', rr.team_id,
        'ownerName', (select public.get_display_name(rt.owner_id) from public.room_teams rt where rt.room_id = v_room.id and rt.team_id = rr.team_id and rt.owner_id is not null),
        'isClaimed', rr.is_claimed, 'underMinSquad', rr.under_min_squad, 'minSquadWarning', rr.min_squad_warning,
        'score', rr.score, 'batting', rr.batting, 'bowling', rr.bowling,
        'recentForm', rr.recent_form, 'balance', rr.balance, 'depth', rr.depth, 'value', rr.value_score,
        'confidence', rr.confidence, 'squadCount', rr.squad_count, 'purse', rr.purse,
        'explanation', rr.explanation
      ) order by rr.rank_order asc
    ), '[]'::jsonb) into v_results
    from public.room_results rr
    where rr.room_id = v_room.id and rr.is_claimed = true;

    select coalesce(jsonb_agg(
      jsonb_build_object(
        'id', rr.team_id, 'ownerName', null, 'isClaimed', false,
        'underMinSquad', rr.under_min_squad, 'minSquadWarning', rr.min_squad_warning,
        'score', rr.score, 'batting', rr.batting, 'bowling', rr.bowling,
        'recentForm', rr.recent_form, 'balance', rr.balance, 'depth', rr.depth, 'value', rr.value_score,
        'confidence', rr.confidence, 'squadCount', rr.squad_count, 'purse', rr.purse,
        'explanation', rr.explanation
      ) order by rr.score desc, rr.team_id asc
    ), '[]'::jsonb) into v_unclaimed_results
    from public.room_results rr
    where rr.room_id = v_room.id and rr.is_claimed = false;

    -- Awards ONLY consider claimed teams!
    select jsonb_build_object('key','bestSquad','title','Best Squad','teamId',team_id,'detail','Score ' || score || ' pts')
    into v_best_squad from public.room_results where room_id = v_room.id and is_claimed = true order by rank_order asc limit 1;

    select jsonb_build_object('key','bestBatting','title','Best Batting','teamId',team_id,'detail','Batting ' || batting)
    into v_best_bat from public.room_results where room_id = v_room.id and is_claimed = true order by batting desc, score desc, team_id asc limit 1;

    select jsonb_build_object('key','bestBowling','title','Best Bowling','teamId',team_id,'detail','Bowling ' || bowling)
    into v_best_bowl from public.room_results where room_id = v_room.id and is_claimed = true order by bowling desc, score desc, team_id asc limit 1;

    select jsonb_build_object('key','bestBalance','title','Best Balance','teamId',team_id,'detail','Balance ' || balance)
    into v_best_bal from public.room_results where room_id = v_room.id and is_claimed = true order by balance desc, score desc, team_id asc limit 1;

    select jsonb_build_object('key','costliestSigning','title','Costliest Signing','teamId',sp.team_id,'playerName',p.name,'detail',p.name || ' for ' || public.format_money(sp.price))
    into v_costliest from public.squad_players sp
    join public.players p on p.id = sp.player_id
    join public.room_teams rt on rt.room_id = sp.room_id and rt.team_id = sp.team_id
    where sp.room_id = v_room.id and sp.is_retained = false and rt.owner_id is not null
    order by sp.price desc, p.name asc limit 1;

    select jsonb_build_object('key','biggestBargain','title','Biggest Bargain','teamId',sp.team_id,'playerName',p.name,'detail',p.name || ' at ' || public.format_money(sp.price) || ' (rating ' || p.rating || ')')
    into v_bargain from public.squad_players sp
    join public.players p on p.id = sp.player_id
    join public.room_teams rt on rt.room_id = sp.room_id and rt.team_id = sp.team_id
    where sp.room_id = v_room.id and sp.is_retained = false and p.rating is not null and rt.owner_id is not null
    order by (greatest(p.base_price, p.rating * 6) - sp.price) desc, sp.price asc, p.name asc limit 1;

    v_awards := jsonb_build_array(
      coalesce(v_best_squad, jsonb_build_object('key','bestSquad','title','Best Squad','teamId',null,'detail','No claimed teams')),
      coalesce(v_best_bat, jsonb_build_object('key','bestBatting','title','Best Batting','teamId',null,'detail','No claimed teams')),
      coalesce(v_best_bowl, jsonb_build_object('key','bestBowling','title','Best Bowling','teamId',null,'detail','No claimed teams')),
      coalesce(v_best_bal, jsonb_build_object('key','bestBalance','title','Best Balance','teamId',null,'detail','No claimed teams')),
      coalesce(v_bargain, jsonb_build_object('key','biggestBargain','title','Biggest Bargain','teamId',null,'detail','Requires rated auction buys')),
      coalesce(v_costliest, jsonb_build_object('key','costliestSigning','title','Costliest Signing','teamId',null,'detail','No auction buys yet'))
    );
  end if;

  return jsonb_build_object(
    'error', null,
    'code', v_room.code,
    'roomName', v_room.room_name,
    'mode', v_room.mode,
    'isPrivate', v_room.is_private,
    'hostId', v_room.host_id,
    'hostName', v_room.host_name,
    'status', v_room.status,
    'isPaused', v_room.is_paused,
    'pausedRemainingMs', v_room.paused_remaining_ms,
    'isHost', (v_room.host_id = v_uid),
    'myRole', v_my_role,
    'myReady', coalesce(v_my_ready, false),
    'mine', v_mine,
    'rules', jsonb_build_object(
      'purse', v_room.purse_limit,
      'minSquad', v_room.min_squad,
      'maxSquad', v_room.max_squad,
      'maxOverseas', v_room.max_overseas,
      'retentions', v_room.retentions,
      'minBase', v_room.min_base,
      'timer', v_room.timer_ms,
      'extend', v_room.extend_ms,
      'increments', jsonb_build_object(
        'under100', v_room.inc_under_100,
        'under200', v_room.inc_under_200,
        'under500', v_room.inc_under_500,
        'over500', v_room.inc_over_500
      ),
      'isCustom', v_room.is_custom_rules,
      'label', v_room.rules_label
    ),
    'lot', v_room.current_lot,
    'total', coalesce(array_length(v_room.player_ids, 1), 0),
    'currentSet', v_current_set,
    'playerSets', coalesce(v_room.player_sets, '[]'::jsonb),
    'player', v_player,
    'bid', v_room.current_bid,
    'bidSeq', v_room.bid_seq,
    'leader', v_room.leader_team,
    'next', v_next,
    'lotEndsAt', v_room.lot_ends_at,
    'serverNow', now(),
    'last', v_room.last_event,
    'optedOutTeams', coalesce(v_room.opted_out_teams, '{}'),
    'rematchCode', v_room.rematch_code,
    'teams', coalesce(v_teams, '[]'::jsonb),
    'members', v_members,
    'spectators', v_spectators,
    'lotBids', coalesce(v_lot_bids, '[]'::jsonb),
    'salesLog', v_sales_log,
    'results', v_results,
    'unclaimedResults', v_unclaimed_results,
    'awards', v_awards
  );
end;
$$;

-- ============================================================================
-- 13. PUBLIC SHAREABLE RESULTS LINK (/results/[code]) — finished rooms only
-- ============================================================================
create or replace function public.get_public_results(p_code text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_room public.rooms%rowtype;
  v_best_squad jsonb;
  v_best_bat jsonb;
  v_best_bowl jsonb;
  v_best_bal jsonb;
  v_costliest jsonb;
  v_bargain jsonb;
  v_sales_log jsonb;
begin
  select * into v_room from public.rooms where code = trim(p_code);
  if not found then
    return jsonb_build_object('error', 'No room found with that code.');
  end if;
  if v_room.status <> 'done' then
    return jsonb_build_object('error', 'Results are available after the auction finishes.');
  end if;

  select jsonb_build_object('key','bestSquad','title','Best Squad','teamId',team_id,'detail','Score ' || score || ' pts')
  into v_best_squad from public.room_results where room_id = v_room.id and is_claimed = true order by rank_order asc limit 1;

  select jsonb_build_object('key','bestBatting','title','Best Batting','teamId',team_id,'detail','Batting ' || batting)
  into v_best_bat from public.room_results where room_id = v_room.id and is_claimed = true order by batting desc, score desc, team_id asc limit 1;

  select jsonb_build_object('key','bestBowling','title','Best Bowling','teamId',team_id,'detail','Bowling ' || bowling)
  into v_best_bowl from public.room_results where room_id = v_room.id and is_claimed = true order by bowling desc, score desc, team_id asc limit 1;

  select jsonb_build_object('key','bestBalance','title','Best Balance','teamId',team_id,'detail','Balance ' || balance)
  into v_best_bal from public.room_results where room_id = v_room.id and is_claimed = true order by balance desc, score desc, team_id asc limit 1;

  select jsonb_build_object('key','costliestSigning','title','Costliest Signing','teamId',sp.team_id,'playerName',p.name,'detail',p.name || ' for ' || public.format_money(sp.price))
  into v_costliest from public.squad_players sp
  join public.players p on p.id = sp.player_id
  join public.room_teams rt on rt.room_id = sp.room_id and rt.team_id = sp.team_id
  where sp.room_id = v_room.id and sp.is_retained = false and rt.owner_id is not null
  order by sp.price desc, p.name asc limit 1;

  select jsonb_build_object('key','biggestBargain','title','Biggest Bargain','teamId',sp.team_id,'playerName',p.name,'detail',p.name || ' at ' || public.format_money(sp.price) || ' (rating ' || p.rating || ')')
  into v_bargain from public.squad_players sp
  join public.players p on p.id = sp.player_id
  join public.room_teams rt on rt.room_id = sp.room_id and rt.team_id = sp.team_id
  where sp.room_id = v_room.id and sp.is_retained = false and p.rating is not null and rt.owner_id is not null
  order by (greatest(p.base_price, p.rating * 6) - sp.price) desc, sp.price asc, p.name asc limit 1;

  select coalesce(jsonb_agg(jsonb_build_object(
    'lotIndex', sp.lot_index, 'playerId', p.id, 'playerName', p.name, 'role', p.role,
    'overseas', p.overseas, 'teamId', sp.team_id, 'price', sp.price, 'soldAt', sp.sold_at
  ) order by sp.sold_at desc), '[]'::jsonb) into v_sales_log
  from (select * from public.squad_players where room_id = v_room.id and is_retained = false order by sold_at desc limit 100) sp
  join public.players p on p.id = sp.player_id;

  return jsonb_build_object(
    'error', null,
    'code', v_room.code,
    'roomName', v_room.room_name,
    'mode', v_room.mode,
    'status', v_room.status,
    'rules', jsonb_build_object(
      'purse', v_room.purse_limit, 'minSquad', v_room.min_squad, 'maxSquad', v_room.max_squad,
      'maxOverseas', v_room.max_overseas, 'retentions', v_room.retentions, 'minBase', v_room.min_base,
      'timer', v_room.timer_ms, 'extend', v_room.extend_ms,
      'increments', jsonb_build_object('under100', v_room.inc_under_100, 'under200', v_room.inc_under_200, 'under500', v_room.inc_under_500, 'over500', v_room.inc_over_500),
      'isCustom', v_room.is_custom_rules, 'label', v_room.rules_label
    ),
    'results', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', rr.team_id,
        'ownerName', (select public.get_display_name(rt.owner_id) from public.room_teams rt where rt.room_id = v_room.id and rt.team_id = rr.team_id and rt.owner_id is not null),
        'isClaimed', rr.is_claimed, 'underMinSquad', rr.under_min_squad, 'minSquadWarning', rr.min_squad_warning,
        'score', rr.score, 'batting', rr.batting, 'bowling', rr.bowling,
        'recentForm', rr.recent_form, 'balance', rr.balance, 'depth', rr.depth, 'value', rr.value_score,
        'confidence', rr.confidence, 'squadCount', rr.squad_count, 'purse', rr.purse,
        'explanation', rr.explanation
      ) order by rr.rank_order asc), '[]'::jsonb)
      from public.room_results rr where rr.room_id = v_room.id and rr.is_claimed = true
    ),
    'unclaimedResults', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', rr.team_id, 'ownerName', null, 'isClaimed', false,
        'underMinSquad', rr.under_min_squad, 'minSquadWarning', rr.min_squad_warning,
        'score', rr.score, 'batting', rr.batting, 'bowling', rr.bowling,
        'recentForm', rr.recent_form, 'balance', rr.balance, 'depth', rr.depth, 'value', rr.value_score,
        'confidence', rr.confidence, 'squadCount', rr.squad_count, 'purse', rr.purse,
        'explanation', rr.explanation
      ) order by rr.score desc, rr.team_id asc), '[]'::jsonb)
      from public.room_results rr where rr.room_id = v_room.id and rr.is_claimed = false
    ),
    'teams', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', rt.team_id, 'purse', rt.purse, 'taken', (rt.owner_id is not null), 'isMine', false,
        'ownerName', case when rt.owner_id is not null then public.get_display_name(rt.owner_id) else null end,
        'squad', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', p.id, 'name', p.name, 'role', p.role, 'overseas', p.overseas,
            'nationality', p.nationality, 'base', p.base_price, 'rating', p.rating,
            'price', sp.price, 'isRetained', sp.is_retained
          ) order by sp.is_retained desc, sp.sold_at asc, p.name asc)
          from public.squad_players sp join public.players p on p.id = sp.player_id
          where sp.room_id = v_room.id and sp.team_id = rt.team_id
        ), '[]'::jsonb)
      ) order by rt.team_id), '[]'::jsonb)
      from public.room_teams rt where rt.room_id = v_room.id
    ),
    'salesLog', v_sales_log,
    'awards', jsonb_build_array(
      coalesce(v_best_squad, jsonb_build_object('key','bestSquad','title','Best Squad','teamId',null,'detail','No claimed teams')),
      coalesce(v_best_bat, jsonb_build_object('key','bestBatting','title','Best Batting','teamId',null,'detail','No claimed teams')),
      coalesce(v_best_bowl, jsonb_build_object('key','bestBowling','title','Best Bowling','teamId',null,'detail','No claimed teams')),
      coalesce(v_best_bal, jsonb_build_object('key','bestBalance','title','Best Balance','teamId',null,'detail','No claimed teams')),
      coalesce(v_bargain, jsonb_build_object('key','biggestBargain','title','Biggest Bargain','teamId',null,'detail','Requires rated auction buys')),
      coalesce(v_costliest, jsonb_build_object('key','costliestSigning','title','Costliest Signing','teamId',null,'detail','No auction buys yet'))
    )
  );
end;
$$;
