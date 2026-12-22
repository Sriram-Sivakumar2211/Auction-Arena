-- Auction Arena: Migration 0008 — Unsold Accelerated Round, Server-Validated
-- Jump Bids (+50L/+1Cr/+2Cr), Single-Event Broadcasts on Secondary Host/Lobby RPCs,
-- and Free-Tier DB Cleanup RPC.
-- Safe on live DB (idempotent DDL, create or replace, never edits 0001-0007).

-- ============================================================================
-- 1. ADDITIVE COLUMNS FOR UNSOLD TRACKING & ACCELERATED ROUNDS
-- ============================================================================
alter table public.rooms add column if not exists unsold_player_ids bigint[] not null default '{}';
alter table public.rooms add column if not exists round_number integer not null default 1;

-- ============================================================================
-- 2. UPDATED PLACE_BID WITH OPTIONAL SERVER-VALIDATED JUMP BID
--    p_is_jump = false (default): strict p_amount = v_expected (unchanged)
--    p_is_jump = true: allows raise >= v_expected, <= v_expected + 1000 (max +₹10 Cr),
--                      multiple of 5 L, subject to purse reserve / squad / OS limits.
-- ============================================================================
drop function if exists public.place_bid(text, integer, text);

create or replace function public.place_bid(
  p_code text,
  p_amount integer,
  p_request_id text default null,
  p_is_jump boolean default false
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_team public.room_teams%rowtype;
  v_player public.players%rowtype;
  v_now timestamptz := now();
  v_expected integer;
  v_next_after integer;
  v_reserve integer;
  v_new_ends_at timestamptz;
  v_new_seq integer;
  v_name text;
  v_rl text;
  v_cached jsonb;
  v_bid_id bigint;
  v_bid_entry jsonb;
  v_chat_patch jsonb;
  v_res jsonb;
  v_valid_amount boolean;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  -- Lock strictly the room row via idx_rooms_code
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found then
    return jsonb_build_object('error', 'Room not found.');
  end if;

  -- Idempotency check FIRST so retries never double-charge or false-reject
  if p_request_id is not null and p_request_id <> '' then
    select response into v_cached
    from public.bid_requests
    where room_id = v_room.id and user_id = v_uid and request_id = p_request_id;
    if found then
      return v_cached || jsonb_build_object('deduplicated', true);
    end if;
  end if;

  if public.is_kicked_from_room(v_room.id) then
    return jsonb_build_object('error', 'You were removed from this room.');
  end if;

  if v_room.is_paused then
    return jsonb_build_object(
      'error', 'Auction is paused.',
      'isPaused', true, 'bid', v_room.current_bid, 'leader', v_room.leader_team,
      'bidSeq', v_room.bid_seq, 'serverNow', v_now
    );
  end if;

  if v_room.status <> 'live' or v_room.lot_ends_at is null or v_now >= v_room.lot_ends_at then
    return jsonb_build_object(
      'error', 'Bidding is closed.',
      'closed', true, 'status', v_room.status, 'bid', v_room.current_bid,
      'leader', v_room.leader_team, 'bidSeq', v_room.bid_seq, 'serverNow', v_now
    );
  end if;

  select * into v_team from public.room_teams
  where room_id = v_room.id and owner_id = v_uid;
  if not found then
    return jsonb_build_object('error', 'Pick a franchise first.');
  end if;

  if v_team.team_id = any(v_room.opted_out_teams) then
    return jsonb_build_object('error', 'You marked Not interested for this player.');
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

  if v_room.leader_team = v_team.team_id then
    return jsonb_build_object(
      'error', 'You already hold the highest bid.',
      'bid', v_room.current_bid, 'leader', v_room.leader_team,
      'next', v_expected, 'bidSeq', v_room.bid_seq,
      'lotEndsAt', v_room.lot_ends_at, 'serverNow', v_now
    );
  end if;

  if coalesce(p_is_jump, false) then
    -- Jump bid must be strictly >= current next bid, capped at +₹10 Cr over expected, and multiple of 5 L
    v_valid_amount := (
      p_amount is not null
      and p_amount >= v_expected
      and p_amount <= v_expected + 1000
      and (p_amount % 5 = 0)
    );
    if not v_valid_amount then
      if p_amount is not null and p_amount < v_expected then
        return jsonb_build_object(
          'error', 'Outbid — next bid is now ' || public.format_money(v_expected) || '.',
          'outbid', true, 'expected', v_expected,
          'bid', v_room.current_bid, 'leader', v_room.leader_team,
          'leaderName', case when v_room.leader_team is not null then (
            select public.get_display_name(rt.owner_id) from public.room_teams rt
            where rt.room_id = v_room.id and rt.team_id = v_room.leader_team
          ) else null end,
          'next', v_expected, 'lot', v_room.current_lot, 'bidSeq', v_room.bid_seq,
          'lotEndsAt', v_room.lot_ends_at, 'purse', v_team.purse, 'serverNow', v_now
        );
      end if;
      return jsonb_build_object('error', 'Jump bid must be in ₹5 L steps and at most ₹10 Cr above the next bid.');
    end if;
  elsif p_amount <> v_expected then
    return jsonb_build_object(
      'error', 'Outbid — next bid is now ' || public.format_money(v_expected) || '.',
      'outbid', true,
      'expected', v_expected,
      'bid', v_room.current_bid,
      'leader', v_room.leader_team,
      'leaderName', case when v_room.leader_team is not null then (
        select public.get_display_name(rt.owner_id) from public.room_teams rt
        where rt.room_id = v_room.id and rt.team_id = v_room.leader_team
      ) else null end,
      'next', v_expected,
      'lot', v_room.current_lot,
      'bidSeq', v_room.bid_seq,
      'lotEndsAt', v_room.lot_ends_at,
      'purse', v_team.purse,
      'serverNow', v_now
    );
  end if;

  if v_team.squad_count >= v_room.max_squad then
    return jsonb_build_object('error', 'Squad is full.');
  end if;
  if v_player.overseas and v_team.overseas_count >= v_room.max_overseas then
    return jsonb_build_object('error', 'Overseas limit reached.');
  end if;
  v_reserve := greatest(0, v_room.min_squad - v_team.squad_count - 1) * v_room.min_base;
  if v_team.purse - p_amount < v_reserve then
    return jsonb_build_object('error', 'Keep enough purse to fill your minimum squad.');
  end if;

  v_rl := public.check_rate_limit(v_uid, 'bid', 150, 120);
  if v_rl is not null then
    return jsonb_build_object('error', v_rl);
  end if;

  if v_room.extend_ms > 0 and (extract(epoch from (v_room.lot_ends_at - v_now)) * 1000) < v_room.extend_ms then
    v_new_ends_at := v_now + (v_room.extend_ms || ' milliseconds')::interval;
  else
    v_new_ends_at := v_room.lot_ends_at;
  end if;

  v_new_seq := v_room.bid_seq + 1;
  v_name := public.get_display_name(v_uid);
  v_next_after := public.next_bid_amount_custom(
    v_team.team_id, p_amount, v_player.base_price,
    v_room.inc_under_100, v_room.inc_under_200, v_room.inc_under_500, v_room.inc_over_500
  );

  perform set_config('app.skip_broadcast', '1', true);

  insert into public.bids (room_id, lot_index, player_id, team_id, user_id, amount)
  values (v_room.id, v_room.current_lot, v_player.id, v_team.team_id, v_uid, p_amount)
  returning id into v_bid_id;

  update public.rooms
  set
    current_bid = p_amount,
    leader_team = v_team.team_id,
    lot_ends_at = v_new_ends_at,
    bid_seq = v_new_seq,
    last_activity_at = v_now,
    updated_at = v_now
  where id = v_room.id;

  v_chat_patch := public.append_system_message(
    v_room.id, v_room.code, 'bid',
    v_team.team_id || ' (' || v_name || ') bids ' || public.format_money(p_amount) ||
      case when coalesce(p_is_jump, false) then ' [jump]' else '' end || ' on ' || v_player.name,
    jsonb_build_object('lot', v_room.current_lot, 'teamId', v_team.team_id, 'amount', p_amount, 'jump', coalesce(p_is_jump, false)),
    v_room.current_lot,
    false
  );

  v_bid_entry := jsonb_build_object(
    'id', v_bid_id,
    'teamId', v_team.team_id,
    'userId', v_uid,
    'senderName', v_name,
    'amount', p_amount,
    'createdAt', v_now
  );

  perform public.emit_room_event(v_room.code, 'lot_patch', jsonb_build_object(
    'lot', v_room.current_lot,
    'bid', p_amount,
    'leader', v_team.team_id,
    'leaderName', v_name,
    'next', v_next_after,
    'bidSeq', v_new_seq,
    'lotEndsAt', v_new_ends_at,
    'serverNow', v_now,
    'bidEntry', v_bid_entry,
    'chatPatch', v_chat_patch
  ));

  v_res := jsonb_build_object(
    'error', null,
    'lot', v_room.current_lot,
    'bid', p_amount,
    'leader', v_team.team_id,
    'leaderName', v_name,
    'next', v_next_after,
    'bidSeq', v_new_seq,
    'lotEndsAt', v_new_ends_at,
    'purse', v_team.purse,
    'bidEntry', v_bid_entry,
    'chatPatch', v_chat_patch,
    'serverNow', v_now
  );

  if p_request_id is not null and p_request_id <> '' then
    insert into public.bid_requests (room_id, user_id, request_id, lot_index, response)
    values (v_room.id, v_uid, p_request_id, v_room.current_lot, v_res)
    on conflict (room_id, user_id, request_id) do nothing;
  end if;

  return v_res;
end;
$$;

-- ============================================================================
-- 3. UPDATE CLOSE_CURRENT_LOT_INTERNAL TO RECORD UNSOLD PLAYERS
-- ============================================================================
create or replace function public.close_current_lot_internal(
  p_room public.rooms,
  p_reason text default 'timer'
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_now timestamptz := now();
  v_player public.players%rowtype;
  v_next_player public.players%rowtype;
  v_msg text;
  v_next_lot integer;
  v_total integer;
  v_leader_name text;
  v_new_seq integer := p_room.bid_seq + 1;
  v_sold_team public.room_teams%rowtype;
  v_sale_entry jsonb := null;
  v_chat_msgs jsonb := '[]'::jsonb;
  v_c1 jsonb;
  v_c2 jsonb;
  v_next_player_json jsonb := null;
  v_next_set jsonb := null;
  v_next_bid integer := 0;
  v_new_ends_at timestamptz := null;
  v_unsold_ids bigint[] := coalesce(p_room.unsold_player_ids, '{}');
begin
  perform set_config('app.skip_broadcast', '1', true);

  select * into v_player from public.players
  where id = p_room.player_ids[p_room.current_lot + 1];

  if p_reason <> 'skip' and p_room.leader_team is not null and v_player.id is not null then
    update public.room_teams
    set purse = greatest(0, purse - p_room.current_bid)
    where room_id = p_room.id and team_id = p_room.leader_team
    returning * into v_sold_team;

    insert into public.squad_players (room_id, team_id, player_id, price, lot_index, is_retained)
    values (p_room.id, p_room.leader_team, v_player.id, p_room.current_bid, p_room.current_lot, false)
    on conflict (room_id, player_id) do nothing;

    select * into v_sold_team from public.room_teams
    where room_id = p_room.id and team_id = p_room.leader_team;

    select public.get_display_name(v_sold_team.owner_id) into v_leader_name;
    v_msg := 'SOLD: ' || v_player.name || ' to ' || p_room.leader_team || ' for ' || public.format_money(p_room.current_bid);

    v_sale_entry := jsonb_build_object(
      'lotIndex', p_room.current_lot, 'playerId', v_player.id, 'playerName', v_player.name,
      'role', v_player.role, 'overseas', v_player.overseas, 'teamId', p_room.leader_team,
      'price', p_room.current_bid, 'soldAt', v_now,
      'base', v_player.base_price, 'rating', v_player.rating, 'nationality', v_player.nationality,
      'isRetained', false
    );

    v_c1 := public.append_system_message(
      p_room.id, p_room.code, 'sold', v_msg,
      jsonb_build_object('lot', p_room.current_lot, 'playerName', v_player.name, 'teamId', p_room.leader_team, 'price', p_room.current_bid, 'ownerName', v_leader_name),
      null, false
    );
    v_chat_msgs := v_chat_msgs || jsonb_build_array(v_c1->'message');
  else
    if v_player.id is not null and not (v_player.id = any(v_unsold_ids)) then
      v_unsold_ids := array_append(v_unsold_ids, v_player.id);
    end if;

    if p_reason = 'skip' or p_reason = 'all_out' then
      v_msg := 'UNSOLD: ' || coalesce(v_player.name, 'Player') || ' (skipped, nobody interested)';
    else
      v_msg := 'UNSOLD: ' || coalesce(v_player.name, 'Player');
    end if;

    v_c1 := public.append_system_message(
      p_room.id, p_room.code, 'unsold', v_msg,
      jsonb_build_object('lot', p_room.current_lot, 'playerName', coalesce(v_player.name, 'Player'), 'skipped', (p_reason in ('skip','all_out'))),
      null, false
    );
    v_chat_msgs := v_chat_msgs || jsonb_build_array(v_c1->'message');
  end if;

  v_next_lot := p_room.current_lot + 1;
  v_total := coalesce(array_length(p_room.player_ids, 1), 0);

  if v_next_lot >= v_total then
    update public.rooms
    set
      status = 'done', is_paused = false, paused_remaining_ms = null,
      current_lot = v_next_lot, current_bid = 0, leader_team = null,
      opted_out_teams = '{}', lot_ends_at = null, last_event = v_msg,
      unsold_player_ids = v_unsold_ids,
      bid_seq = v_new_seq, updated_at = v_now, last_activity_at = v_now
    where id = p_room.id;

    perform public.compute_room_results(p_room.id);
    delete from public.bid_requests where room_id = p_room.id;

    v_c2 := public.append_system_message(p_room.id, p_room.code, 'finished', 'Auction finished! Final rankings are ready.', null, null, false);
    v_chat_msgs := v_chat_msgs || jsonb_build_array(v_c2->'message');

    perform public.emit_room_event(p_room.code, 'lot_closed', jsonb_build_object(
      'status', 'done', 'lot', v_next_lot, 'last', v_msg, 'bidSeq', v_new_seq,
      'unsoldCount', coalesce(array_length(v_unsold_ids, 1), 0),
      'roundNumber', p_room.round_number,
      'soldTeam', case when v_sold_team.id is not null then jsonb_build_object(
        'id', v_sold_team.team_id, 'purse', v_sold_team.purse,
        'squadCount', v_sold_team.squad_count, 'overseasCount', v_sold_team.overseas_count
      ) else null end,
      'saleEntry', v_sale_entry,
      'chatMessages', v_chat_msgs,
      'serverNow', v_now
    ));

    return jsonb_build_object('error', null, 'message', v_msg, 'status', 'done', 'closed', true, 'bidSeq', v_new_seq, 'unsoldCount', coalesce(array_length(v_unsold_ids, 1), 0));
  end if;

  v_new_ends_at := v_now + (p_room.timer_ms || ' milliseconds')::interval;

  update public.rooms
  set
    current_lot = v_next_lot, is_paused = false, paused_remaining_ms = null,
    current_bid = 0, leader_team = null, opted_out_teams = '{}',
    lot_ends_at = v_new_ends_at, last_event = v_msg,
    unsold_player_ids = v_unsold_ids,
    bid_seq = v_new_seq, updated_at = v_now, last_activity_at = v_now
  where id = p_room.id;

  select * into v_next_player from public.players where id = p_room.player_ids[v_next_lot + 1];
  if found then
    v_next_bid := v_next_player.base_price;
    v_next_player_json := jsonb_build_object(
      'id', v_next_player.id, 'name', v_next_player.name, 'role', v_next_player.role,
      'overseas', v_next_player.overseas, 'nationality', v_next_player.nationality,
      'capped', v_next_player.capped, 'age', v_next_player.age,
      'battingStyle', v_next_player.batting_style, 'bowlingStyle', v_next_player.bowling_style,
      'base', v_next_player.base_price, 'rating', v_next_player.rating,
      'confidence', v_next_player.confidence, 'stats', v_next_player.stats,
      'verified', v_next_player.verified, 'sourceUrl', v_next_player.source_url,
      'sourceDate', v_next_player.source_date
    );

    select elem - 'playerIds' into v_next_set
    from jsonb_array_elements(coalesce(p_room.player_sets, '[]'::jsonb)) as elem
    where v_next_lot >= (elem->>'startIndex')::integer
      and v_next_lot < (elem->>'startIndex')::integer + (elem->>'count')::integer
    limit 1;

    v_c2 := public.append_system_message(
      p_room.id, p_room.code, 'intro',
      'Lot ' || (v_next_lot + 1) || ': ' || v_next_player.name || ' (' || v_next_player.role || ', base ' || public.format_money(v_next_player.base_price) || ')',
      jsonb_build_object('lot', v_next_lot, 'playerId', v_next_player.id, 'playerName', v_next_player.name),
      null, false
    );
    v_chat_msgs := v_chat_msgs || jsonb_build_array(v_c2->'message');
  end if;

  perform public.emit_room_event(p_room.code, 'lot_closed', jsonb_build_object(
    'status', 'live',
    'lot', v_next_lot,
    'last', v_msg,
    'bid', 0,
    'leader', null,
    'next', v_next_bid,
    'bidSeq', v_new_seq,
    'lotEndsAt', v_new_ends_at,
    'serverNow', v_now,
    'unsoldCount', coalesce(array_length(v_unsold_ids, 1), 0),
    'roundNumber', p_room.round_number,
    'player', v_next_player_json,
    'currentSet', v_next_set,
    'soldTeam', case when v_sold_team.id is not null then jsonb_build_object(
      'id', v_sold_team.team_id, 'purse', v_sold_team.purse,
      'squadCount', v_sold_team.squad_count, 'overseasCount', v_sold_team.overseas_count
    ) else null end,
    'saleEntry', v_sale_entry,
    'chatMessages', v_chat_msgs
  ));

  return jsonb_build_object(
    'error', null, 'message', v_msg, 'status', 'live',
    'closed', true, 'nextLot', v_next_lot, 'bidSeq', v_new_seq,
    'unsoldCount', coalesce(array_length(v_unsold_ids, 1), 0)
  );
end;
$$;

-- ============================================================================
-- 4. ACCELERATED ROUND: RE-AUCTION UNSOLD PLAYERS (HOST ONLY)
-- ============================================================================
create or replace function public.start_accelerated_round(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_unsold bigint[];
  v_unsold_count integer;
  v_new_round integer;
  v_start_lot integer;
  v_new_player_ids bigint[];
  v_new_sets jsonb;
  v_first_player public.players%rowtype;
  v_new_seq integer;
  v_now timestamptz := now();
  v_chat jsonb;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid then
    return jsonb_build_object('error', 'Only the host can start an accelerated round.');
  end if;
  if v_room.status not in ('live', 'done') then
    return jsonb_build_object('error', 'Start the auction first.');
  end if;

  -- Filter out any player that was later sold
  select coalesce(array_agg(uid_val order by ord), '{}')
  into v_unsold
  from unnest(coalesce(v_room.unsold_player_ids, '{}')) with ordinality as u(uid_val, ord)
  where not exists (
    select 1 from public.squad_players sp
    where sp.room_id = v_room.id and sp.player_id = u.uid_val
  );

  v_unsold_count := coalesce(array_length(v_unsold, 1), 0);
  if v_unsold_count = 0 then
    return jsonb_build_object('error', 'No unsold players available to re-auction.');
  end if;

  v_new_round := coalesce(v_room.round_number, 1) + 1;
  v_start_lot := coalesce(array_length(v_room.player_ids, 1), 0);
  v_new_player_ids := v_room.player_ids || v_unsold;
  v_new_sets := coalesce(v_room.player_sets, '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
    'name', 'Accelerated R' || v_new_round,
    'role', 'BAT',
    'startIndex', v_start_lot,
    'count', v_unsold_count,
    'playerIds', to_jsonb(v_unsold)
  ));
  v_new_seq := v_room.bid_seq + 1;

  perform set_config('app.skip_broadcast', '1', true);

  update public.rooms
  set
    status = 'live',
    is_paused = false,
    paused_remaining_ms = null,
    player_ids = v_new_player_ids,
    player_sets = v_new_sets,
    unsold_player_ids = '{}',
    round_number = v_new_round,
    current_lot = v_start_lot,
    current_bid = 0,
    leader_team = null,
    opted_out_teams = '{}',
    lot_ends_at = v_now + (v_room.timer_ms || ' milliseconds')::interval,
    last_event = 'Accelerated Round ' || v_new_round || ' (' || v_unsold_count || ' unsold players)',
    bid_seq = v_new_seq,
    updated_at = v_now,
    last_activity_at = v_now
  where id = v_room.id;

  v_chat := public.append_system_message(
    v_room.id, v_room.code, 'start',
    'Accelerated Round ' || v_new_round || ' started with ' || v_unsold_count || ' unsold player(s)!',
    jsonb_build_object('round', v_new_round, 'count', v_unsold_count),
    null, false
  );

  select * into v_first_player from public.players where id = v_unsold[1];
  perform public.emit_room_event(v_room.code, 'state_changed', jsonb_build_object(
    'bidSeq', v_new_seq,
    'roundNumber', v_new_round,
    'chatMessage', v_chat->'message'
  ));

  return jsonb_build_object(
    'error', null,
    'roundNumber', v_new_round,
    'unsoldCount', v_unsold_count,
    'startLot', v_start_lot,
    'firstPlayer', coalesce(v_first_player.name, '')
  );
end;
$$;

-- ============================================================================
-- 5. SINGLE-EVENT BROADCAST ON SECONDARY LOBBY / HOST RPCs
-- ============================================================================
create or replace function public.pick_team(p_code text, p_team_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_team public.room_teams%rowtype;
  v_member public.room_members%rowtype;
  v_prev_team text;
  v_name text := public.get_display_name(v_uid);
  v_new_seq integer;
  v_chat jsonb;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found then return jsonb_build_object('error', 'No room found with that code.'); end if;
  if v_room.status <> 'waiting' then return jsonb_build_object('error', 'Cannot change franchises once the auction starts.'); end if;

  select * into v_member from public.room_members where room_id = v_room.id and user_id = v_uid;
  if found and v_member.kicked then return jsonb_build_object('error', 'You were removed from this room by the host.'); end if;
  if found and v_member.role = 'spectator' then return jsonb_build_object('error', 'Spectators cannot pick a franchise.'); end if;

  select * into v_team from public.room_teams
  where room_id = v_room.id and team_id = upper(trim(p_team_id)) for update;
  if not found then return jsonb_build_object('error', 'Invalid franchise.'); end if;
  if v_team.owner_id is not null and v_team.owner_id <> v_uid then
    return jsonb_build_object('error', 'That franchise is already taken.');
  end if;

  perform set_config('app.skip_broadcast', '1', true);

  select team_id into v_prev_team from public.room_teams
  where room_id = v_room.id and owner_id = v_uid and team_id <> v_team.team_id;

  update public.room_teams set owner_id = null, is_ready = false
  where room_id = v_room.id and owner_id = v_uid and team_id <> v_team.team_id;

  update public.room_teams set owner_id = v_uid, is_ready = false where id = v_team.id;

  insert into public.room_members (room_id, user_id, role, kicked)
  values (v_room.id, v_uid, 'player', false)
  on conflict (room_id, user_id) do update set role = 'player', kicked = false, last_seen_at = now();

  v_new_seq := v_room.bid_seq + 1;
  update public.rooms set bid_seq = v_new_seq, updated_at = now() where id = v_room.id;

  v_chat := public.append_system_message(
    v_room.id, v_room.code, 'pick',
    case
      when v_prev_team is not null then v_name || ' switched from ' || v_prev_team || ' to ' || v_team.team_id || '.'
      else v_name || ' picked ' || v_team.team_id || '.'
    end,
    jsonb_build_object('teamId', v_team.team_id),
    null, false
  );

  perform public.emit_room_event(v_room.code, 'state_changed', jsonb_build_object(
    'bidSeq', v_new_seq,
    'chatMessage', v_chat->'message'
  ));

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
  v_new_seq integer;
  v_chat jsonb;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.status <> 'waiting' then
    return jsonb_build_object('error', 'Ready status can only change in the waiting room.');
  end if;
  select * into v_team from public.room_teams where room_id = v_room.id and owner_id = v_uid for update;
  if not found then return jsonb_build_object('error', 'Pick a franchise first.'); end if;

  perform set_config('app.skip_broadcast', '1', true);
  v_new_seq := v_room.bid_seq + 1;
  update public.room_teams set is_ready = p_ready where id = v_team.id;
  update public.rooms set bid_seq = v_new_seq, updated_at = now() where id = v_room.id;

  v_chat := public.append_system_message(
    v_room.id, v_room.code, 'ready',
    v_name || ' (' || v_team.team_id || ') is ' || case when p_ready then 'ready.' else 'not ready.' end,
    jsonb_build_object('teamId', v_team.team_id, 'ready', p_ready),
    null, false
  );

  perform public.emit_room_event(v_room.code, 'state_changed', jsonb_build_object(
    'bidSeq', v_new_seq,
    'chatMessage', v_chat->'message'
  ));

  return jsonb_build_object('error', null, 'ready', p_ready);
end;
$$;

create or replace function public.pause_auction(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_rem integer;
  v_new_seq integer;
  v_chat jsonb;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid or v_room.status <> 'live' then
    return jsonb_build_object('error', 'Only the host can pause a live auction.');
  end if;
  if v_room.is_paused then return jsonb_build_object('error', null); end if;

  perform set_config('app.skip_broadcast', '1', true);
  v_rem := greatest(1000, floor(extract(epoch from (coalesce(v_room.lot_ends_at, now()) - now())) * 1000)::integer);
  v_new_seq := v_room.bid_seq + 1;

  update public.rooms
  set is_paused = true, paused_remaining_ms = v_rem, lot_ends_at = null, bid_seq = v_new_seq, updated_at = now()
  where id = v_room.id;

  v_chat := public.append_system_message(v_room.id, v_room.code, 'pause', 'Auction paused by host.', null, null, false);
  perform public.emit_room_event(v_room.code, 'state_changed', jsonb_build_object(
    'bidSeq', v_new_seq, 'chatMessage', v_chat->'message'
  ));
  return jsonb_build_object('error', null);
end;
$$;

create or replace function public.resume_auction(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_rem integer;
  v_new_seq integer;
  v_chat jsonb;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid or v_room.status <> 'live' then
    return jsonb_build_object('error', 'Only the host can resume the auction.');
  end if;
  if not v_room.is_paused then return jsonb_build_object('error', null); end if;

  perform set_config('app.skip_broadcast', '1', true);
  v_rem := greatest(2000, coalesce(v_room.paused_remaining_ms, v_room.timer_ms));
  v_new_seq := v_room.bid_seq + 1;

  update public.rooms
  set is_paused = false, paused_remaining_ms = null,
      lot_ends_at = now() + (v_rem || ' milliseconds')::interval,
      bid_seq = v_new_seq, updated_at = now()
  where id = v_room.id;

  v_chat := public.append_system_message(v_room.id, v_room.code, 'resume', 'Auction resumed by host.', null, null, false);
  perform public.emit_room_event(v_room.code, 'state_changed', jsonb_build_object(
    'bidSeq', v_new_seq, 'chatMessage', v_chat->'message'
  ));
  return jsonb_build_object('error', null);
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
  v_new_seq integer;
  v_chat jsonb;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid then return jsonb_build_object('error', 'Only the host can kick members.'); end if;
  if p_target_user_id = v_uid then return jsonb_build_object('error', 'You cannot kick yourself.'); end if;

  select * into v_team from public.room_teams where room_id = v_room.id and owner_id = p_target_user_id for update;

  v_was_leader := (v_room.status = 'live' and v_team.team_id is not null and v_room.leader_team = v_team.team_id);
  if v_was_leader and not p_confirm_leader then
    return jsonb_build_object(
      'error', v_target_name || ' (' || v_team.team_id || ') is currently leading the bid. Confirm kick to proceed.',
      'requiresConfirm', true
    );
  end if;

  perform set_config('app.skip_broadcast', '1', true);
  if v_team.id is not null then
    update public.room_teams set owner_id = null, is_ready = false where id = v_team.id;
  end if;

  insert into public.room_members (room_id, user_id, role, kicked, kicked_reason)
  values (v_room.id, p_target_user_id, 'player', true, 'Removed by host')
  on conflict (room_id, user_id) do update set kicked = true, kicked_reason = 'Removed by host';

  v_new_seq := v_room.bid_seq + 1;
  if v_was_leader then
    update public.rooms set current_bid = 0, leader_team = null, bid_seq = v_new_seq, updated_at = now() where id = v_room.id;
  else
    update public.rooms set bid_seq = v_new_seq, updated_at = now() where id = v_room.id;
  end if;

  v_chat := public.append_system_message(
    v_room.id, v_room.code, 'kick',
    v_target_name || case when v_team.team_id is not null then ' (' || v_team.team_id || ')' else '' end || ' was removed by the host.',
    jsonb_build_object('userId', p_target_user_id),
    null, false
  );

  perform public.emit_room_event(v_room.code, 'state_changed', jsonb_build_object(
    'bidSeq', v_new_seq, 'chatMessage', v_chat->'message'
  ));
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
  v_new_seq integer;
  v_chat jsonb;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid then return jsonb_build_object('error', 'Only the host can transfer host.'); end if;
  if p_target_user_id = v_uid then return jsonb_build_object('error', 'You are already the host.'); end if;
  if not exists (
    select 1 from public.room_members rm where rm.room_id = v_room.id and rm.user_id = p_target_user_id and rm.kicked = false and rm.role = 'player'
  ) and not exists (
    select 1 from public.room_teams rt where rt.room_id = v_room.id and rt.owner_id = p_target_user_id
  ) then
    return jsonb_build_object('error', 'Choose an active player in this room.');
  end if;

  perform set_config('app.skip_broadcast', '1', true);
  v_new_seq := v_room.bid_seq + 1;
  update public.rooms set host_id = p_target_user_id, host_name = v_target_name, bid_seq = v_new_seq, updated_at = now() where id = v_room.id;

  v_chat := public.append_system_message(v_room.id, v_room.code, 'host', 'Host transferred to ' || v_target_name || '.', jsonb_build_object('userId', p_target_user_id), null, false);
  perform public.emit_room_event(v_room.code, 'state_changed', jsonb_build_object(
    'bidSeq', v_new_seq, 'chatMessage', v_chat->'message'
  ));
  return jsonb_build_object('error', null);
end;
$$;

create or replace function public.start_auction(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_taken integer;
  v_unready integer;
  v_first_player public.players%rowtype;
  v_new_seq integer;
  v_c1 jsonb;
  v_c2 jsonb;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid or v_room.status <> 'waiting' then
    return jsonb_build_object('error', 'Only the host can start the auction.');
  end if;

  select count(*), count(*) filter (where is_ready = false) into v_taken, v_unready
  from public.room_teams where room_id = v_room.id and owner_id is not null;

  if v_taken < 2 then return jsonb_build_object('error', 'At least 2 franchises must be taken to start.'); end if;
  if v_unready > 0 then return jsonb_build_object('error', 'Every seated player must be ready before starting.'); end if;

  perform set_config('app.skip_broadcast', '1', true);
  v_new_seq := v_room.bid_seq + 1;

  update public.rooms
  set
    status = 'live', is_paused = false, paused_remaining_ms = null,
    current_lot = 0, current_bid = 0, leader_team = null, opted_out_teams = '{}',
    lot_ends_at = now() + (v_room.timer_ms || ' milliseconds')::interval,
    last_event = 'Auction started!', bid_seq = v_new_seq, updated_at = now(), last_activity_at = now()
  where id = v_room.id;

  v_c1 := public.append_system_message(v_room.id, v_room.code, 'start', 'Auction started!', null, null, false);
  select * into v_first_player from public.players where id = v_room.player_ids[1];
  if found then
    v_c2 := public.append_system_message(
      v_room.id, v_room.code, 'intro',
      'Lot 1: ' || v_first_player.name || ' (' || v_first_player.role || ', base ' || public.format_money(v_first_player.base_price) || ')',
      jsonb_build_object('lot', 0, 'playerId', v_first_player.id, 'playerName', v_first_player.name),
      null, false
    );
  end if;

  perform public.emit_room_event(v_room.code, 'state_changed', jsonb_build_object(
    'bidSeq', v_new_seq,
    'chatMessages', case when v_c2 is not null then jsonb_build_array(v_c1->'message', v_c2->'message') else jsonb_build_array(v_c1->'message') end
  ));
  return jsonb_build_object('error', null);
end;
$$;

-- ============================================================================
-- 6. EXPOSE unsoldCount & roundNumber IN get_room_dynamic_state
-- ============================================================================
create or replace function public.get_room_dynamic_state(
  p_code text,
  p_include_my_squad boolean default false
) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_player jsonb := null;
  v_current_set jsonb := null;
  v_upcoming jsonb := '[]'::jsonb;
  v_teams jsonb;
  v_members jsonb;
  v_spectators jsonb;
  v_lot_bids jsonb := '[]'::jsonb;
  v_sales_log jsonb := '[]'::jsonb;
  v_my_squad jsonb := '[]'::jsonb;
  v_results jsonb := null;
  v_unclaimed_results jsonb := null;
  v_awards jsonb := null;
  v_mine text;
  v_my_ready boolean := false;
  v_my_role text := 'player';
  v_next integer := 0;
  v_best_squad jsonb;
  v_best_bat jsonb;
  v_best_bowl jsonb;
  v_best_bal jsonb;
  v_costliest jsonb;
  v_bargain jsonb;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  select * into v_room from public.rooms where code = trim(p_code);
  if not found then return jsonb_build_object('error', 'No room found with that code.'); end if;
  if public.is_kicked_from_room(v_room.id) then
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
      'stats', p.stats, 'verified', p.verified, 'sourceUrl', p.source_url, 'sourceDate', p.source_date
    ) into v_player
    from public.players p
    where p.id = v_room.player_ids[v_room.current_lot + 1];

    if v_player is not null then
      v_next := public.next_bid_amount_custom(
        v_room.leader_team, v_room.current_bid, (v_player->>'base')::integer,
        v_room.inc_under_100, v_room.inc_under_200, v_room.inc_under_500, v_room.inc_over_500
      );
    end if;

    select coalesce(jsonb_agg(jsonb_build_object(
      'id', p.id, 'name', p.name, 'role', p.role, 'overseas', p.overseas, 'base', p.base_price, 'rating', p.rating
    ) order by u.ord), '[]'::jsonb)
    into v_upcoming
    from unnest(v_room.player_ids[v_room.current_lot + 2 : least(coalesce(array_length(v_room.player_ids, 1), 0), v_room.current_lot + 5)])
      with ordinality as u(pid, ord)
    join public.players p on p.id = u.pid;

    select elem - 'playerIds' into v_current_set
    from jsonb_array_elements(coalesce(v_room.player_sets, '[]'::jsonb)) as elem
    where v_room.current_lot >= (elem->>'startIndex')::integer
      and v_room.current_lot < (elem->>'startIndex')::integer + (elem->>'count')::integer
    limit 1;
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', rt.team_id, 'purse', rt.purse, 'taken', (rt.owner_id is not null),
      'isMine', (rt.owner_id = v_uid), 'ownerId', rt.owner_id,
      'ownerName', case when rt.owner_id is not null then public.get_display_name(rt.owner_id) else null end,
      'isReady', rt.is_ready, 'optedOut', (rt.team_id = any(v_room.opted_out_teams)),
      'squadCount', rt.squad_count, 'overseasCount', rt.overseas_count
    ) order by rt.team_id
  ), '[]'::jsonb) into v_teams
  from public.room_teams rt where rt.room_id = v_room.id;

  if p_include_my_squad and v_mine is not null then
    select coalesce(jsonb_agg(
      jsonb_build_object(
        'id', p.id, 'name', p.name, 'role', p.role, 'overseas', p.overseas,
        'nationality', p.nationality, 'base', p.base_price, 'rating', p.rating,
        'confidence', p.confidence, 'price', sp.price, 'isRetained', sp.is_retained,
        'economy', case when p.stats is not null and (p.stats->>'economy') is not null then (p.stats->>'economy')::numeric else null end
      ) order by sp.is_retained desc, sp.sold_at desc, p.name asc
    ), '[]'::jsonb) into v_my_squad
    from public.squad_players sp join public.players p on p.id = sp.player_id
    where sp.room_id = v_room.id and sp.team_id = v_mine;
  end if;

  if v_room.status = 'waiting' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'userId', rm.user_id, 'displayName', public.get_display_name(rm.user_id),
      'role', rm.role,
      'teamId', (select rt.team_id from public.room_teams rt where rt.room_id = v_room.id and rt.owner_id = rm.user_id limit 1),
      'isReady', coalesce((select rt.is_ready from public.room_teams rt where rt.room_id = v_room.id and rt.owner_id = rm.user_id limit 1), false),
      'isHost', (rm.user_id = v_room.host_id)
    ) order by rm.joined_at asc), '[]'::jsonb) into v_members
    from public.room_members rm where rm.room_id = v_room.id and rm.kicked = false and rm.role = 'player';

    select coalesce(jsonb_agg(jsonb_build_object(
      'userId', rm.user_id, 'displayName', public.get_display_name(rm.user_id),
      'role', rm.role, 'teamId', null, 'isReady', false, 'isHost', false
    ) order by rm.joined_at asc), '[]'::jsonb) into v_spectators
    from public.room_members rm where rm.room_id = v_room.id and rm.kicked = false and rm.role = 'spectator';
  end if;

  if v_room.status = 'live' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', b.id, 'teamId', b.team_id, 'userId', b.user_id,
      'senderName', public.get_display_name(b.user_id), 'amount', b.amount, 'createdAt', b.created_at
    ) order by b.id desc), '[]'::jsonb) into v_lot_bids
    from (select * from public.bids where room_id = v_room.id and lot_index = v_room.current_lot order by id desc limit 10) b;

    select coalesce(jsonb_agg(jsonb_build_object(
      'lotIndex', sp.lot_index, 'playerId', p.id, 'playerName', p.name, 'role', p.role,
      'overseas', p.overseas, 'teamId', sp.team_id, 'price', sp.price, 'soldAt', sp.sold_at
    ) order by sp.sold_at desc), '[]'::jsonb) into v_sales_log
    from (select * from public.squad_players where room_id = v_room.id and is_retained = false order by sold_at desc limit 20) sp
    join public.players p on p.id = sp.player_id;
  end if;

  if v_room.status = 'done' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', rr.team_id,
      'ownerName', (select public.get_display_name(rt.owner_id) from public.room_teams rt where rt.room_id = v_room.id and rt.team_id = rr.team_id and rt.owner_id is not null),
      'isClaimed', rr.is_claimed, 'underMinSquad', rr.under_min_squad, 'minSquadWarning', rr.min_squad_warning,
      'score', rr.score, 'batting', rr.batting, 'bowling', rr.bowling,
      'recentForm', rr.recent_form, 'balance', rr.balance, 'depth', rr.depth, 'value', rr.value_score,
      'confidence', rr.confidence, 'squadCount', rr.squad_count, 'purse', rr.purse,
      'explanation', rr.explanation
    ) order by rr.rank_order asc), '[]'::jsonb) into v_results
    from public.room_results rr where rr.room_id = v_room.id and rr.is_claimed = true;

    select coalesce(jsonb_agg(jsonb_build_object(
      'id', rr.team_id, 'ownerName', null, 'isClaimed', false,
      'underMinSquad', rr.under_min_squad, 'minSquadWarning', rr.min_squad_warning,
      'score', rr.score, 'batting', rr.batting, 'bowling', rr.bowling,
      'recentForm', rr.recent_form, 'balance', rr.balance, 'depth', rr.depth, 'value', rr.value_score,
      'confidence', rr.confidence, 'squadCount', rr.squad_count, 'purse', rr.purse,
      'explanation', rr.explanation
    ) order by rr.score desc, rr.team_id asc), '[]'::jsonb) into v_unclaimed_results
    from public.room_results rr where rr.room_id = v_room.id and rr.is_claimed = false;

    select jsonb_build_object('key','bestSquad','title','Best Squad','teamId',team_id,'detail','Score ' || score || ' pts')
    into v_best_squad from public.room_results where room_id = v_room.id and is_claimed = true order by rank_order asc limit 1;
    select jsonb_build_object('key','bestBatting','title','Best Batting','teamId',team_id,'detail','Batting ' || batting)
    into v_best_bat from public.room_results where room_id = v_room.id and is_claimed = true order by batting desc, score desc, team_id asc limit 1;
    select jsonb_build_object('key','bestBowling','title','Best Bowling','teamId',team_id,'detail','Bowling ' || bowling)
    into v_best_bowl from public.room_results where room_id = v_room.id and is_claimed = true order by bowling desc, score desc, team_id asc limit 1;
    select jsonb_build_object('key','bestBalance','title','Best Balance','teamId',team_id,'detail','Balance ' || balance)
    into v_best_bal from public.room_results where room_id = v_room.id and is_claimed = true order by balance desc, score desc, team_id asc limit 1;
    select jsonb_build_object('key','costliestSigning','title','Costliest Signing','teamId',sp.team_id,'playerName',p.name,'detail',p.name || ' for ' || public.format_money(sp.price))
    into v_costliest from public.squad_players sp join public.players p on p.id = sp.player_id join public.room_teams rt on rt.room_id = sp.room_id and rt.team_id = sp.team_id
    where sp.room_id = v_room.id and sp.is_retained = false and rt.owner_id is not null order by sp.price desc, p.name asc limit 1;
    select jsonb_build_object('key','biggestBargain','title','Biggest Bargain','teamId',sp.team_id,'playerName',p.name,'detail',p.name || ' at ' || public.format_money(sp.price) || ' (rating ' || p.rating || ')')
    into v_bargain from public.squad_players sp join public.players p on p.id = sp.player_id join public.room_teams rt on rt.room_id = sp.room_id and rt.team_id = sp.team_id
    where sp.room_id = v_room.id and sp.is_retained = false and p.rating is not null and rt.owner_id is not null order by (greatest(p.base_price, p.rating * 6) - sp.price) desc, sp.price asc, p.name asc limit 1;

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
    'error', null, 'code', v_room.code, 'roomName', v_room.room_name, 'mode', v_room.mode,
    'isPrivate', v_room.is_private, 'hostId', v_room.host_id, 'hostName', v_room.host_name,
    'status', v_room.status, 'isPaused', v_room.is_paused, 'pausedRemainingMs', v_room.paused_remaining_ms,
    'isHost', (v_room.host_id = v_uid), 'myRole', v_my_role, 'myReady', coalesce(v_my_ready, false),
    'mine', v_mine, 'lot', v_room.current_lot, 'total', coalesce(array_length(v_room.player_ids, 1), 0),
    'roundNumber', coalesce(v_room.round_number, 1),
    'unsoldCount', coalesce(array_length(v_room.unsold_player_ids, 1), 0),
    'currentSet', v_current_set, 'upcomingPlayers', v_upcoming, 'player', v_player,
    'bid', v_room.current_bid, 'bidSeq', v_room.bid_seq, 'leader', v_room.leader_team,
    'next', v_next, 'lotEndsAt', v_room.lot_ends_at, 'serverNow', now(), 'last', v_room.last_event,
    'optedOutTeams', coalesce(v_room.opted_out_teams, '{}'), 'rematchCode', v_room.rematch_code,
    'teams', v_teams, 'mySquad', v_my_squad, 'members', v_members, 'spectators', v_spectators,
    'lotBids', v_lot_bids, 'salesLog', v_sales_log, 'results', v_results,
    'unclaimedResults', v_unclaimed_results, 'awards', v_awards
  );
end;
$$;

-- ============================================================================
-- 7. FREE-TIER DB CLEANUP RPC (run via pg_cron or SQL Editor)
-- ============================================================================
create or replace function public.cleanup_old_auction_data(p_days integer default 30)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_keep_days integer := greatest(7, coalesce(p_days, 30));
  v_del_reqs integer := 0;
  v_del_rl integer := 0;
  v_del_rooms integer := 0;
begin
  delete from public.bid_requests where created_at < now() - interval '1 day';
  get diagnostics v_del_reqs = row_count;

  delete from public.rate_limits where last_at < now() - interval '2 days';
  get diagnostics v_del_rl = row_count;

  delete from public.rooms
  where status in ('waiting', 'done')
    and coalesce(last_activity_at, updated_at, created_at) < now() - (v_keep_days || ' days')::interval;
  get diagnostics v_del_rooms = row_count;

  return jsonb_build_object(
    'deletedBidRequests', v_del_reqs,
    'deletedRateLimits', v_del_rl,
    'deletedRooms', v_del_rooms,
    'keptDays', v_keep_days
  );
end;
$$;

-- Lock down cleanup_old_auction_data from browser clients
revoke execute on function public.cleanup_old_auction_data(integer) from public, anon, authenticated;
