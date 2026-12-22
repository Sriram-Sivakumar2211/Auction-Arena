-- Auction Arena: Migration 0009 — Mega Pool Era (active vs classic),
-- Host Toggle 'Include classic players', and Unrated/Neutral-50 Award Guards.
-- Safe on live DB (idempotent DDL, create or replace, never edits 0001-0008).

-- 1. ADD ERA COLUMN & INCLUDE_CLASSIC FLAG
alter table public.players add column if not exists era text not null default 'active';
alter table public.players drop constraint if exists players_era_check;
alter table public.players add constraint players_era_check check (era in ('active', 'classic'));
create index if not exists idx_players_pool_era on public.players (pool_type, era, role);

alter table public.rooms add column if not exists include_classic boolean not null default false;

-- Classify mega_real rows from verified data/mega_pool.json (593 active, 424 classic)
update public.players set era = 'active' where pool_type = 'mega_real';
update public.players set era = 'classic' where pool_type = 'mega_real' and id in (
  500002,500003,500004,500006,500009,500015,500016,500017,500021,500023,500027,500028,500031,500032,500033,500035,500036,500037,500038,500039,500041,500043,500047,500050,500054,500056,500057,500058,500059,500060,500062,500063,500064,500065,500066,500067,500068,500072,500073,500074,500077,500078,500079,500083,500085,500086,500087,500089,500090,500093,500094,500095,500096,500099,500101,500103,500108,500109,500110,500112,500113,500114,500115,500117,500118,500119,500121,500122,500123,500124,500125,500127,500131,500135,500136,500138,500139,500142,500143,500145,500147,500150,500152,500153,500154,500155,500157,500158,500161,500164,500165,500167,500168,500169,500171,500175,500178,500180,500181,500182,500184,500187,500188,500189,500190,500191,500192,500193,500195,500197,500199,500200,500204,500208,500214,500215,500217,500218,500220,500222,500223,500224,500225,500226,500227,500230,500234,500235,500236,500237,500238,500241,500243,500244,500246,500250,500252,500253,500254,500259,500260,500261,500264,500265,500266,500268,500269,500271,500273,500275,500276,500277,500279,500280,500282,500283,500284,500287,500288,500289,500291,500293,500295,500296,500297,500298,500299,500302,500303,500304,500306,500307,500308,500311,500312,500314,500317,500318,500319,500320,500321,500322,500323,500325,500327,500328,500334,500336,500337,500341,500342,500347,500348,500351,500352,500353,500354,500355,500356,500357,500358,500360,500362,500367,500373,500374,500378,500379,500380,500381,500383,500384,500385,500386,500387,500389,500391,500393,500394,500397,500398,500407,500410,500411,500413,500414,500415,500416,500419,500421,500423,500424,500427,500428,500429,500430,500431,500432,500433,500437,500441,500442,500445,500446,500447,500450,500451,500452,500458,500464,500465,500466,500467,500468,500470,500472,500474,500476,500478,500480,500483,500484,500485,500487,500490,500492,500494,500496,500498,500499,500500,500501,500503,500506,500507,500509,500510,500511,500512,500513,500514,500515,500517,500520,500522,500525,500526,500527,500528,500529,500531,500532,500535,500536,500538,500539,500541,500542,500543,500544,500547,500548,500551,500552,500553,500558,500560,500561,500565,500567,500569,500570,500572,500573,500574,500579,500580,500583,500585,500591,500592,500593,500594,500595,500597,500598,500599,500601,500604,500607,500608,500609,500610,500617,500620,500623,500626,500627,500628,500631,500632,500633,500636,500637,500638,500639,500640,500641,500642,500643,500646,500647,500651,500653,500655,500657,500658,500659,500660,500661,500664,500667,500668,500669,500671,500674,500675,500676,500678,500679,500680,500681,500682,500684,500686,500690,500691,500692,500693,500696,500698,500699,500702,500705,500712,500719,500721,500726,500728,500729,500730,500732,500737,500739,500742,500743,500745,500748,500749,500750,500751,500752,500753,500754,500755,500756,500758,500759,500762,500763,500767,500768,500769,500770,500773,500774,500776,500777,500778,500779,500782,500784,500785,500787
);

-- 2. ROLE-BASED SET BUILDER WITH ERA FILTER & CLASSIC SETS AFTER ACTIVE SETS
drop function if exists public.build_room_sets(text, text);

create or replace function public.build_room_sets(
  p_pool_type text,
  p_seed text,
  p_include_classic boolean default false
) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_era text;
  v_era_list text[];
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
  v_era_sets jsonb;
  v_final_sets jsonb := '[]'::jsonb;
  v_all_ids bigint[] := '{}';
  v_cursor integer := 0;
  v_rec jsonb;
begin
  if p_pool_type = 'mega_real' and coalesce(p_include_classic, false) then
    v_era_list := array['active', 'classic'];
  elsif p_pool_type = 'mega_real' then
    v_era_list := array['active'];
  else
    v_era_list := array['all'];
  end if;

  foreach v_era in array v_era_list loop
    v_era_sets := '[]'::jsonb;

    foreach v_role in array array['BAT', 'WK', 'AR', 'BOWL'] loop
      v_role_label := case v_role
        when 'BAT' then 'Batters'
        when 'WK' then 'Wicketkeepers'
        when 'AR' then 'All-rounders'
        else 'Bowlers'
      end;
      if v_era = 'classic' then
        v_role_label := 'Classic ' || v_role_label;
      end if;

      select array_agg(id order by base_price desc, coalesce(rating, 50) desc, id asc)
      into v_role_ids
      from public.players
      where pool_type = p_pool_type
        and role = v_role
        and (v_era = 'all' or era = v_era);

      v_total := coalesce(array_length(v_role_ids, 1), 0);
      if v_total = 0 then continue; end if;

      v_num_sets := greatest(1, ceil(v_total::numeric / 8.0)::integer);
      v_chunk := ceil(v_total::numeric / v_num_sets::numeric)::integer;
      v_offset := 1;
      v_idx := 1;

      while v_offset <= v_total loop
        v_slice := v_role_ids[v_offset : least(v_total, v_offset + v_chunk - 1)];
        select array_agg(pid order by md5(p_seed || ':set:' || v_era || ':' || v_role || ':' || v_idx || ':' || pid::text))
        into v_shuffled
        from unnest(v_slice) as pid;

        v_era_sets := v_era_sets || jsonb_build_array(jsonb_build_object(
          'name', v_role_label || ' ' || v_idx,
          'role', v_role,
          'era', case when v_era = 'classic' then 'classic' else 'active' end,
          'count', coalesce(array_length(v_shuffled, 1), 0),
          'playerIds', to_jsonb(coalesce(v_shuffled, '{}'::bigint[])),
          'sortKey', md5(p_seed || ':order:' || v_era || ':' || v_role || ':' || v_idx)
        ));

        v_offset := v_offset + v_chunk;
        v_idx := v_idx + 1;
      end loop;
    end loop;

    -- Append this era's shuffled sets so all classic sets strictly follow active sets
    for v_rec in
      select elem from jsonb_array_elements(v_era_sets) as elem
      order by elem->>'sortKey' asc
    loop
      v_shuffled := array(select jsonb_array_elements_text(v_rec->'playerIds')::bigint);
      v_final_sets := v_final_sets || jsonb_build_array(jsonb_build_object(
        'name', v_rec->>'name',
        'role', v_rec->>'role',
        'era', v_rec->>'era',
        'startIndex', v_cursor,
        'count', (v_rec->>'count')::integer,
        'playerIds', v_rec->'playerIds'
      ));
      v_all_ids := v_all_ids || coalesce(v_shuffled, '{}'::bigint[]);
      v_cursor := v_cursor + (v_rec->>'count')::integer;
    end loop;
  end loop;

  return jsonb_build_object('playerIds', to_jsonb(v_all_ids), 'sets', v_final_sets);
end;
$$;

-- 3. CREATE_ROOM WITH p_include_classic TOGGLE
drop function if exists public.create_room(text, boolean, text, jsonb, text, text);

create or replace function public.create_room(
  p_mode text default 'replay_2027',
  p_is_private boolean default true,
  p_host_name text default null,
  p_rules jsonb default null,
  p_room_name text default 'Auction Room',
  p_preset text default 'custom',
  p_include_classic boolean default false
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
  v_inc_classic boolean := false;
begin
  if v_uid is null then return jsonb_build_object('error', 'Authentication required'); end if;
  v_rl := public.check_rate_limit(v_uid, 'create_room', 2000, 10);
  if v_rl is not null then return jsonb_build_object('error', v_rl); end if;
  if p_mode not in ('replay_2027', 'mega') then return jsonb_build_object('error', 'Invalid auction mode.'); end if;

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

  if p_rules is not null and jsonb_typeof(p_rules) = 'object' and p_rules ? 'timerSec' then
    v_timer_sec := coalesce((p_rules->>'timerSec')::integer, 15);
  end if;
  if p_rules is not null and jsonb_typeof(p_rules) = 'object' and p_rules ? 'extendSec' then
    v_extend_sec := coalesce((p_rules->>'extendSec')::integer, 5);
  end if;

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
    v_purse := 13000; v_min_squad := 18; v_max_squad := 25; v_max_overseas := 8;
    v_retentions := 0; v_min_base := 30; v_is_custom := false;
    v_label := 'IPL 2027 pre-auction (295 pool + 181 retained)';
    v_pool_type := 'replay_2027';
  else
    v_inc_classic := coalesce(p_include_classic, false);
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

    if exists (select 1 from public.players where pool_type = 'mega_real') then
      v_pool_type := 'mega_real';
    else
      v_pool_type := 'mega';
    end if;

    if v_inc_classic then
      v_label := 'Custom rules (not official IPL rules) · Includes past players';
    end if;
  end if;

  if v_timer_sec not in (10, 15, 20, 30, 45) then return jsonb_build_object('error', 'Timer per lot must be 10, 15, 20, 30, or 45 seconds.'); end if;
  if v_extend_sec < 0 or v_extend_sec > 15 then return jsonb_build_object('error', 'Anti-sniping extension must be 0 to 15 seconds.'); end if;
  if v_purse < 1000 or v_purse > 50000 then return jsonb_build_object('error', 'Purse must be between ₹10 Cr and ₹500 Cr.'); end if;
  if v_min_squad < 1 or v_min_squad > 30 or v_max_squad < 2 or v_max_squad > 35 or v_min_squad > v_max_squad then return jsonb_build_object('error', 'Invalid squad size limits.'); end if;
  if v_max_overseas < 0 or v_max_overseas > v_max_squad then return jsonb_build_object('error', 'Overseas limit must be between 0 and max squad size.'); end if;
  if v_retentions < 0 or v_retentions > least(10, v_max_squad) then return jsonb_build_object('error', 'Retentions must be 0 to 10 (and <= max squad).'); end if;
  if v_min_base < 5 or v_min_base > 500 then return jsonb_build_object('error', 'Minimum base reserve must be between ₹5 L and ₹5 Cr.'); end if;
  if v_i100 < 1 or v_i100 > 200 or v_i200 < 1 or v_i200 > 200 or v_i500 < 1 or v_i500 > 200 or v_iover < 1 or v_iover > 200 then return jsonb_build_object('error', 'Bid increments must be between ₹1 L and ₹2 Cr.'); end if;

  v_seed := replace(gen_random_uuid()::text, '-', '');
  v_built := public.build_room_sets(v_pool_type, v_seed, v_inc_classic);
  v_player_ids := array(select jsonb_array_elements_text(v_built->'playerIds')::bigint);
  v_sets := v_built->'sets';

  if coalesce(array_length(v_player_ids, 1), 0) = 0 then
    return jsonb_build_object('error', 'Player pool is empty. Run migrations 0003, 0005, and 0009.');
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
    include_classic, opted_out_teams, is_paused, bid_seq, last_activity_at
  )
  values (
    v_code, v_room_name, v_uid, v_host_name, p_mode, p_is_private, v_purse,
    v_min_squad, v_max_squad, v_max_overseas, v_retentions, v_min_base,
    v_timer_sec * 1000, v_extend_sec * 1000, v_i100, v_i200, v_i500, v_iover,
    v_is_custom, v_label, v_player_ids, v_sets, v_seed,
    v_inc_classic, '{}', false, 1, now()
  )
  returning id into v_room_id;

  foreach v_team in array v_teams loop
    if p_mode = 'replay_2027' then
      v_team_purse := case v_team
        when 'CSK' then 3405 when 'DC' then 3950 when 'GT' then 905
        when 'KKR' then 4165 when 'LSG' then 5085 when 'MI' then 3025
        when 'PBKS' then 2460 when 'RR' then 2705 when 'RCB' then 1415
        when 'SRH' then 4015 else v_purse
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

  return jsonb_build_object('error', null, 'code', v_code, 'room_id', v_room_id, 'includeClassic', v_inc_classic);
end;
$$;

-- 4. UPDATE get_public_results TO NEVER LET NEUTRAL-50/UNRATED EARN AN AWARD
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
  if not found then return jsonb_build_object('error', 'No room found with that code.'); end if;
  if v_room.status <> 'done' then return jsonb_build_object('error', 'Results are available after the auction finishes.'); end if;

  select jsonb_build_object('key','bestSquad','title','Best Squad','teamId',team_id,'detail','Score ' || score || ' pts')
  into v_best_squad from public.room_results where room_id = v_room.id and is_claimed = true and confidence > 0 order by rank_order asc limit 1;
  select jsonb_build_object('key','bestBatting','title','Best Batting','teamId',team_id,'detail','Batting ' || batting)
  into v_best_bat from public.room_results where room_id = v_room.id and is_claimed = true and confidence > 0 order by batting desc, score desc, team_id asc limit 1;
  select jsonb_build_object('key','bestBowling','title','Best Bowling','teamId',team_id,'detail','Bowling ' || bowling)
  into v_best_bowl from public.room_results where room_id = v_room.id and is_claimed = true and confidence > 0 order by bowling desc, score desc, team_id asc limit 1;
  select jsonb_build_object('key','bestBalance','title','Best Balance','teamId',team_id,'detail','Balance ' || balance)
  into v_best_bal from public.room_results where room_id = v_room.id and is_claimed = true and confidence > 0 order by balance desc, score desc, team_id asc limit 1;
  select jsonb_build_object('key','costliestSigning','title','Costliest Signing','teamId',sp.team_id,'playerName',p.name,'detail',p.name || ' for ' || public.format_money(sp.price))
  into v_costliest from public.squad_players sp join public.players p on p.id = sp.player_id join public.room_teams rt on rt.room_id = sp.room_id and rt.team_id = sp.team_id
  where sp.room_id = v_room.id and sp.is_retained = false and rt.owner_id is not null order by sp.price desc, p.name asc limit 1;
  select jsonb_build_object('key','biggestBargain','title','Biggest Bargain','teamId',sp.team_id,'playerName',p.name,'detail',p.name || ' at ' || public.format_money(sp.price) || ' (rating ' || p.rating || ')')
  into v_bargain from public.squad_players sp join public.players p on p.id = sp.player_id join public.room_teams rt on rt.room_id = sp.room_id and rt.team_id = sp.team_id
  where sp.room_id = v_room.id and sp.is_retained = false and p.rating is not null and coalesce(p.confidence, 0) > 0 and rt.owner_id is not null
  order by (greatest(p.base_price, p.rating * 6) - sp.price) desc, sp.price asc, p.name asc limit 1;

  select coalesce(jsonb_agg(jsonb_build_object(
    'lotIndex', sp.lot_index, 'playerId', p.id, 'playerName', p.name, 'role', p.role,
    'overseas', p.overseas, 'teamId', sp.team_id, 'price', sp.price, 'soldAt', sp.sold_at
  ) order by sp.sold_at desc), '[]'::jsonb) into v_sales_log
  from (select * from public.squad_players where room_id = v_room.id and is_retained = false order by sold_at desc limit 100) sp
  join public.players p on p.id = sp.player_id;

  return jsonb_build_object(
    'error', null, 'code', v_room.code, 'roomName', v_room.room_name, 'mode', v_room.mode, 'status', v_room.status,
    'includeClassic', v_room.include_classic,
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
      coalesce(v_best_squad, jsonb_build_object('key','bestSquad','title','Best Squad','teamId',null,'detail','Requires rated players')),
      coalesce(v_best_bat, jsonb_build_object('key','bestBatting','title','Best Batting','teamId',null,'detail','Requires rated players')),
      coalesce(v_best_bowl, jsonb_build_object('key','bestBowling','title','Best Bowling','teamId',null,'detail','Requires rated players')),
      coalesce(v_best_bal, jsonb_build_object('key','bestBalance','title','Best Balance','teamId',null,'detail','Requires rated players')),
      coalesce(v_bargain, jsonb_build_object('key','biggestBargain','title','Biggest Bargain','teamId',null,'detail','Requires rated auction buys')),
      coalesce(v_costliest, jsonb_build_object('key','costliestSigning','title','Costliest Signing','teamId',null,'detail','No auction buys yet'))
    )
  );
end;
$$;
