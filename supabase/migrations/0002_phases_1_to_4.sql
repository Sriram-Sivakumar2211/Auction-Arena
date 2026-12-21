-- Auction Arena: Migration 0002 — Phases 1 to 4 (Idempotent)
-- Adds:
--   Phase 1: Public/Private rooms, host_name, list_public_rooms, quick_play, set_room_visibility
--   Phase 2: Official IPL 2027 pre-auction starting purses & 68-player eligible pool (rating = null, NO sold prices)
--   Phase 3: Mega Auction custom rules (validated on DB, labeled custom / not official IPL rules)
--   Phase 4: Ranking weights 20/20/20/25/10/5, confidence, explanations, deterministic tie-breakers & 6 awards

-- ============================================================================
-- 1. SCHEMA EXTENSIONS (IDEMPOTENT)
-- ============================================================================
alter table public.players add column if not exists nationality text;
alter table public.players add column if not exists capped boolean;
alter table public.players add column if not exists set_number integer;
alter table public.players add column if not exists confidence numeric(4,2);
alter table public.players add column if not exists stats jsonb;

-- Allow null rating for verified players without stats yet (never invent ratings!)
alter table public.players alter column rating drop not null;
alter table public.players drop constraint if exists players_rating_check;
alter table public.players add constraint players_rating_check check (rating is null or rating between 0 and 100);

alter table public.rooms add column if not exists host_name text not null default 'Host';
alter table public.rooms add column if not exists retentions integer not null default 0;
alter table public.rooms add column if not exists inc_under_100 integer not null default 5;
alter table public.rooms add column if not exists inc_under_200 integer not null default 10;
alter table public.rooms add column if not exists inc_under_500 integer not null default 20;
alter table public.rooms add column if not exists inc_over_500 integer not null default 25;
alter table public.rooms add column if not exists is_custom_rules boolean not null default true;
alter table public.rooms add column if not exists rules_label text not null default 'Custom rules (not official IPL rules)';
alter table public.rooms add column if not exists last_activity_at timestamptz not null default now();

alter table public.room_results add column if not exists recent_form integer not null default 0;
alter table public.room_results add column if not exists value_score integer not null default 0;
alter table public.room_results add column if not exists confidence integer not null default 100;
alter table public.room_results add column if not exists squad_count integer not null default 0;
alter table public.room_results add column if not exists explanation jsonb not null default '[]'::jsonb;

-- ============================================================================
-- 2. SEED OFFICIAL IPL 2027 PRE-AUCTION ELIGIBLE POOL (68 PLAYERS)
--    Source: https://www.iplt20.com/auction/2027 & /teams (fetched 2026-12-21)
--    PRE-AUCTION FIELDS ONLY. Zero sold players/prices/RTM outcomes included.
--    Note: rating is NULL until verified stats (e.g. Cricsheet) are imported.
-- ============================================================================
insert into public.players (id, name, role, overseas, base_price, rating, pool_type, verified, nationality, capped, set_number, confidence)
values
  (100065, 'Shimron Hetmyer', 'BAT', true, 200, null, 'replay_2027', true, 'West Indies', true, 1, 0),
  (100161, 'Rachin Ravindra', 'BAT', true, 200, null, 'replay_2027', true, 'New Zealand', true, 2, 0),
  (158081, 'Nathan Smith', 'AR', true, 100, null, 'replay_2027', true, 'New Zealand', true, 2, 0),
  (159787, 'Ben Stokes', 'AR', true, 200, null, 'replay_2027', true, 'England', true, 2, 0),
  (100168, 'Rahul Tripathi', 'BAT', false, 75, null, 'replay_2027', true, 'India', true, 3, 0),
  (158033, 'Shai Hope', 'WK', true, 200, null, 'replay_2027', true, 'West Indies', true, 3, 0),
  (100028, 'Jaydev Unadkat', 'BOWL', false, 100, null, 'replay_2027', true, 'India', true, 4, 0),
  (100062, 'Tushar Deshpande', 'BOWL', false, 100, null, 'replay_2027', true, 'India', true, 4, 0),
  (100118, 'Trent Boult', 'BOWL', true, 200, null, 'replay_2027', true, 'New Zealand', true, 4, 0),
  (100120, 'Deepak Chahar', 'BOWL', false, 200, null, 'replay_2027', true, 'India', true, 4, 0),
  (100146, 'Akash Deep', 'BOWL', false, 100, null, 'replay_2027', true, 'India', true, 4, 0),
  (100154, 'Matheesha Pathirana', 'BOWL', true, 200, null, 'replay_2027', true, 'Sri Lanka', true, 4, 0),
  (100249, 'Avesh Khan', 'BOWL', false, 200, null, 'replay_2027', true, 'India', true, 4, 0),
  (100260, 'Anrich Nortje', 'BOWL', true, 200, null, 'replay_2027', true, 'South Africa', true, 4, 0),
  (100042, 'Sahil Parakh', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 6, 0),
  (100046, 'Nitish Rana', 'BAT', false, 50, null, 'replay_2027', true, 'India', false, 6, 0),
  (100239, 'Shahrukh Khan', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 6, 0),
  (158124, 'Pukhraj Mann', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 6, 0),
  (160092, 'Uday Saharan', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 6, 0),
  (100111, 'Prashant Veer', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 7, 0),
  (100116, 'Krish Bhagat', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 7, 0),
  (100195, 'Nehal Wadhera', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 7, 0),
  (158159, 'Manvanth Kumar', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 7, 0),
  (217251, 'Sukhdeep Singh Bajwa', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 7, 0),
  (217252, 'Vikalp Tiwari', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 7, 0),
  (100044, 'Abishek Porel', 'WK', false, 40, null, 'replay_2027', true, 'India', false, 8, 0),
  (100080, 'Ravi Singh', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 8, 0),
  (100145, 'Tejasvi Dahiya', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 8, 0),
  (158166, 'Siddharth Joon', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 8, 0),
  (217253, 'SDNV Prasad', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 8, 0),
  (100027, 'Onkar Tarmale', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 9, 0),
  (158117, 'Raj Limbani', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 9, 0),
  (158176, 'Abhilash Shetty', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 9, 0),
  (191388, 'Pratyush Kumar', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 9, 0),
  (158145, 'Kartik Chadha', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 10, 0),
  (158148, 'Bailapudi Yeswanth', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 10, 0),
  (217254, 'Badal Rawat', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 10, 0),
  (158035, 'Tom Curran', 'AR', true, 200, null, 'replay_2027', true, 'England', true, 11, 0),
  (158103, 'Nikhil Chaudhary', 'AR', true, 100, null, 'replay_2027', true, 'Australia', true, 11, 0),
  (160014, 'Dan Lawrence', 'AR', true, 200, null, 'replay_2027', true, 'England', true, 11, 0),
  (217256, 'James Coles', 'AR', true, 75, null, 'replay_2027', true, 'England', true, 11, 0),
  (100098, 'Spencer Johnson', 'BOWL', true, 200, null, 'replay_2027', true, 'Australia', true, 12, 0),
  (158078, 'Shamar Joseph', 'BOWL', true, 75, null, 'replay_2027', true, 'West Indies', true, 12, 0),
  (217257, 'Mahli Beardman', 'BOWL', true, 200, null, 'replay_2027', true, 'Australia', true, 12, 0),
  (217258, 'Sonny Baker', 'BOWL', true, 200, null, 'replay_2027', true, 'England', true, 12, 0),
  (159404, 'Ashwin Hebbar', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 13, 0),
  (217260, 'Kodimela Himateja', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 13, 0),
  (100059, 'Emanjot Singh Chahal', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 14, 0),
  (100082, 'Yudhvir Singh', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 14, 0),
  (217262, 'Md Kounain Quraishi', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 14, 0),
  (217263, 'Samant Jakhar', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 14, 0),
  (217268, 'Vivek Shelar', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 16, 0),
  (158184, 'Jhathavedh Subramanyan', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 17, 0),
  (217275, 'Paul Walter', 'BAT', true, 50, null, 'replay_2027', true, 'England', false, 20, 0),
  (217276, 'Rahul Kumar', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 20, 0),
  (217279, 'Kartik Yadav', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 21, 0),
  (217285, 'Navpreet Singh', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 23, 0),
  (100031, 'Dushmantha Chameera', 'BOWL', true, 100, null, 'replay_2027', true, 'Sri Lanka', true, 26, 0),
  (158258, 'Aryaman Singh', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 28, 0),
  (217299, 'JJ Basson', 'BOWL', true, 30, null, 'replay_2027', true, 'South Africa', false, 29, 0),
  (100205, 'Richard Gleeson', 'BOWL', true, 150, null, 'replay_2027', true, 'England', true, 30, 0),
  (158085, 'Nahid Rana', 'BOWL', true, 200, null, 'replay_2027', true, 'Bangladesh', true, 30, 0),
  (100149, 'Daksh Kamra', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 32, 0),
  (158129, 'Sairaj Patil', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 32, 0),
  (100100, 'Aman Khan', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 35, 0),
  (159909, 'Divyansh Joshi', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 37, 0),
  (191613, 'Yash Rathod', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 38, 0),
  (159781, 'Rohan Rana', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 39, 0)
on conflict (id) do nothing;

select setval('public.players_id_seq', greatest((select coalesce(max(id), 1) from public.players), 101000));

-- ============================================================================
-- 3. HELPER: CUSTOM BID INCREMENT
-- ============================================================================
create or replace function public.next_bid_amount_custom(
  p_leader text,
  p_current_bid integer,
  p_base_price integer,
  p_i100 integer,
  p_i200 integer,
  p_i500 integer,
  p_iover integer
) returns integer language sql immutable as $$
  select case
    when p_leader is null then p_base_price
    when p_current_bid < 100 then p_current_bid + p_i100
    when p_current_bid < 200 then p_current_bid + p_i200
    when p_current_bid < 500 then p_current_bid + p_i500
    else p_current_bid + p_iover
  end;
$$;

-- ============================================================================
-- 4. RPC: CREATE ROOM (supports IPL 2027 pre-auction & Mega custom rules)
-- ============================================================================
drop function if exists public.create_room(text, boolean);
drop function if exists public.create_room(text, boolean, text, jsonb);

create or replace function public.create_room(
  p_mode text default 'mega',
  p_is_private boolean default true,
  p_host_name text default 'Host',
  p_rules jsonb default null
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_code text;
  v_room_id uuid;
  v_player_ids bigint[];
  v_team text;
  v_host_name text;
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
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  if p_mode not in ('replay_2027', 'mega') then
    return jsonb_build_object('error', 'Invalid auction mode');
  end if;

  v_host_name := left(regexp_replace(coalesce(trim(p_host_name), ''), '\s+', ' ', 'g'), 24);
  if v_host_name = '' then
    v_host_name := 'Host';
  end if;

  if p_mode = 'replay_2027' then
    v_purse := 13000;
    v_min_squad := 18;
    v_max_squad := 25;
    v_max_overseas := 8;
    v_retentions := 0;
    v_min_base := 30;
    v_is_custom := false;
    v_label := 'IPL 2027 pre-auction state (partial data)';

    select array_agg(id order by coalesce(set_number, 999), id) into v_player_ids
    from public.players
    where pool_type = 'replay_2027';

    if v_player_ids is null or array_length(v_player_ids, 1) = 0 then
      return jsonb_build_object('error', 'IPL 2027 player pool is empty. Run migration 0002.');
    end if;
  else
    if p_rules is not null and jsonb_typeof(p_rules) = 'object' then
      v_purse := coalesce((p_rules->>'purse')::integer, 12000);
      v_min_squad := coalesce((p_rules->>'minSquad')::integer, 18);
      v_max_squad := coalesce((p_rules->>'maxSquad')::integer, 25);
      v_max_overseas := coalesce((p_rules->>'maxOverseas')::integer, 8);
      v_retentions := coalesce((p_rules->>'retentions')::integer, 0);
      v_min_base := coalesce((p_rules->>'minBase')::integer, 30);
      v_timer_sec := coalesce((p_rules->>'timerSec')::integer, 15);
      v_extend_sec := coalesce((p_rules->>'extendSec')::integer, 5);
      if p_rules ? 'increments' and jsonb_typeof(p_rules->'increments') = 'object' then
        v_i100 := coalesce((p_rules->'increments'->>'under100')::integer, 5);
        v_i200 := coalesce((p_rules->'increments'->>'under200')::integer, 10);
        v_i500 := coalesce((p_rules->'increments'->>'under500')::integer, 20);
        v_iover := coalesce((p_rules->'increments'->>'over500')::integer, 25);
      end if;
    end if;

    if v_purse < 1000 or v_purse > 50000 then
      return jsonb_build_object('error', 'Purse must be between ₹1,000L and ₹50,000L.');
    end if;
    if v_min_squad < 1 or v_min_squad > 30 then
      return jsonb_build_object('error', 'Minimum squad size must be between 1 and 30.');
    end if;
    if v_max_squad < 2 or v_max_squad > 35 then
      return jsonb_build_object('error', 'Maximum squad size must be between 2 and 35.');
    end if;
    if v_min_squad > v_max_squad then
      return jsonb_build_object('error', 'Minimum squad size cannot exceed maximum squad size.');
    end if;
    if v_max_overseas < 0 or v_max_overseas > v_max_squad then
      return jsonb_build_object('error', 'Overseas limit must be between 0 and maximum squad size.');
    end if;
    if v_retentions < 0 or v_retentions > least(10, v_max_squad) then
      return jsonb_build_object('error', 'Retentions must be between 0 and 10 (and <= max squad).');
    end if;
    if v_min_base < 5 or v_min_base > 500 then
      return jsonb_build_object('error', 'Minimum base reserve must be between ₹5L and ₹500L.');
    end if;
    if v_timer_sec < 5 or v_timer_sec > 60 then
      return jsonb_build_object('error', 'Lot timer must be between 5 and 60 seconds.');
    end if;
    if v_extend_sec < 0 or v_extend_sec > 15 then
      return jsonb_build_object('error', 'Bid extension must be between 0 and 15 seconds.');
    end if;
    if v_i100 < 1 or v_i100 > 200 or v_i200 < 1 or v_i200 > 200 or v_i500 < 1 or v_i500 > 200 or v_iover < 1 or v_iover > 200 then
      return jsonb_build_object('error', 'Bid increments must be integers between ₹1L and ₹200L.');
    end if;

    select array_agg(id order by id) into v_player_ids
    from public.players
    where pool_type = 'mega';
  end if;

  loop
    v_code := lpad(floor(random() * 900000 + 100000)::text, 6, '0');
    exit when not exists (select 1 from public.rooms where code = v_code);
  end loop;

  insert into public.rooms (
    code, host_id, host_name, mode, is_private, purse_limit,
    min_squad, max_squad, max_overseas, retentions, min_base,
    timer_ms, extend_ms, inc_under_100, inc_under_200, inc_under_500, inc_over_500,
    is_custom_rules, rules_label, player_ids, last_activity_at
  )
  values (
    v_code, v_uid, v_host_name, p_mode, p_is_private, v_purse,
    v_min_squad, v_max_squad, v_max_overseas, v_retentions, v_min_base,
    v_timer_sec * 1000, v_extend_sec * 1000, v_i100, v_i200, v_i500, v_iover,
    v_is_custom, v_label, coalesce(v_player_ids, '{}'), now()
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

    insert into public.room_teams (room_id, team_id, purse)
    values (v_room_id, v_team, v_team_purse);
  end loop;

  return jsonb_build_object('error', null, 'code', v_code, 'room_id', v_room_id);
end;
$$;

-- ============================================================================
-- 5. RPC: JOIN ROOM (clear error messages for wrong code, full, started, ended)
-- ============================================================================
create or replace function public.join_room(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_is_member boolean;
  v_free integer;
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

  v_is_member := v_room.host_id = v_uid or exists (
    select 1 from public.room_teams where room_id = v_room.id and owner_id = v_uid
  );

  if v_is_member then
    return jsonb_build_object('error', null, 'code', v_room.code, 'room_id', v_room.id);
  end if;

  if v_room.status = 'live' then
    return jsonb_build_object('error', 'This auction has already started. Only existing franchises can rejoin.');
  end if;
  if v_room.status = 'done' then
    return jsonb_build_object('error', 'This auction has already ended.');
  end if;

  select count(*) into v_free from public.room_teams where room_id = v_room.id and owner_id is null;
  if v_free <= 0 then
    return jsonb_build_object('error', 'This room is full (all 10 franchises are taken).');
  end if;

  return jsonb_build_object('error', null, 'code', v_room.code, 'room_id', v_room.id);
end;
$$;

-- ============================================================================
-- 6. RPC: LIST PUBLIC WAITING ROOMS (fullest first)
-- ============================================================================
create or replace function public.list_public_rooms()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(row_to_json(sub)::jsonb), '[]'::jsonb)
  from (
    select
      r.code,
      r.mode,
      r.host_name as "hostName",
      count(rt.id) filter (where rt.owner_id is null)::integer as free,
      count(rt.id) filter (where rt.owner_id is not null)::integer as taken,
      count(rt.id)::integer as total,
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

-- ============================================================================
-- 7. RPC: QUICK PLAY (joins fullest open public room matching mode, or creates)
-- ============================================================================
create or replace function public.quick_play(
  p_mode text default 'mega',
  p_host_name text default 'Host'
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_code text;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  if p_mode not in ('replay_2027', 'mega') then
    return jsonb_build_object('error', 'Invalid auction mode');
  end if;

  select r.code into v_code
  from public.rooms r
  join public.room_teams rt on rt.room_id = r.id
  where r.is_private = false
    and r.status = 'waiting'
    and r.mode = p_mode
  group by r.id
  having count(rt.id) filter (where rt.owner_id is null) > 0
  order by count(rt.id) filter (where rt.owner_id is not null) desc, r.created_at asc, r.code asc
  limit 1;

  if v_code is not null then
    return jsonb_build_object('error', null, 'code', v_code, 'joinedExisting', true);
  end if;

  return public.create_room(p_mode, false, p_host_name, null);
end;
$$;

-- ============================================================================
-- 8. RPC: SET ROOM VISIBILITY (host only in waiting)
-- ============================================================================
create or replace function public.set_room_visibility(
  p_code text,
  p_is_private boolean
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid or v_room.status <> 'waiting' then
    return jsonb_build_object('error', 'Only the host can change room visibility.');
  end if;

  update public.rooms
  set is_private = p_is_private, last_activity_at = now(), updated_at = now()
  where id = v_room.id;

  return jsonb_build_object('error', null, 'isPrivate', p_is_private);
end;
$$;

-- ============================================================================
-- 9. RPC: PLACE BID (respects custom increments & room rules)
-- ============================================================================
create or replace function public.place_bid(p_code text, p_amount integer)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_team public.room_teams%rowtype;
  v_player public.players%rowtype;
  v_now timestamptz := now();
  v_expected integer;
  v_squad_count integer;
  v_overseas_count integer;
  v_reserve integer;
  v_new_ends_at timestamptz;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found then
    return jsonb_build_object('error', 'Room not found');
  end if;

  if v_room.status <> 'live' or v_room.lot_ends_at is null or v_now >= v_room.lot_ends_at then
    return jsonb_build_object('error', 'Bidding is closed');
  end if;

  select * into v_team from public.room_teams
  where room_id = v_room.id and owner_id = v_uid for update;
  if not found then
    return jsonb_build_object('error', 'Pick a franchise first');
  end if;

  if v_room.leader_team = v_team.team_id then
    return jsonb_build_object('error', 'You already hold the highest bid');
  end if;

  select * into v_player from public.players
  where id = v_room.player_ids[v_room.current_lot + 1];
  if not found then
    return jsonb_build_object('error', 'No active player lot');
  end if;

  v_expected := public.next_bid_amount_custom(
    v_room.leader_team, v_room.current_bid, v_player.base_price,
    v_room.inc_under_100, v_room.inc_under_200, v_room.inc_under_500, v_room.inc_over_500
  );
  if p_amount <> v_expected then
    return jsonb_build_object('error', 'The price moved. Bid again', 'expected', v_expected);
  end if;

  select count(*), count(*) filter (where p.overseas)
  into v_squad_count, v_overseas_count
  from public.squad_players sp
  join public.players p on p.id = sp.player_id
  where sp.room_id = v_room.id and sp.team_id = v_team.team_id;

  if v_squad_count >= v_room.max_squad then
    return jsonb_build_object('error', 'Squad is full');
  end if;

  if v_player.overseas and v_overseas_count >= v_room.max_overseas then
    return jsonb_build_object('error', 'Overseas limit reached');
  end if;

  v_reserve := greatest(0, v_room.min_squad - v_squad_count - 1) * v_room.min_base;
  if v_team.purse - p_amount < v_reserve then
    return jsonb_build_object('error', 'Keep enough purse to fill your minimum squad');
  end if;

  if (extract(epoch from (v_room.lot_ends_at - v_now)) * 1000) < v_room.extend_ms then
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
    last_activity_at = v_now,
    updated_at = v_now
  where id = v_room.id;

  return jsonb_build_object('error', null, 'bid', p_amount, 'leader', v_team.team_id, 'lot_ends_at', v_new_ends_at);
end;
$$;

-- ============================================================================
-- 10. RPC: COMPUTE & PERSIST RANKINGS (20/20/20/25/10/5, neutral prior 50)
-- ============================================================================
create or replace function public.compute_room_results(p_room_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.room_results where room_id = p_room_id;

  with team_stats as (
    select
      rt.team_id,
      rt.purse,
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
          select coalesce(p.rating, 50)::numeric as val
          from public.squad_players sp
          join public.players p on p.id = sp.player_id
          where sp.room_id = p_room_id and sp.team_id = rt.team_id
          order by coalesce(p.rating, 50) desc limit 11
        ) rf
      ), 0) as form_raw,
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
  ),
  scored as (
    select
      team_id,
      purse,
      squad_count,
      confidence_pct,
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
    room_id, team_id, score, batting, bowling, recent_form, balance, depth, value_score,
    confidence, squad_count, purse, rank_order, explanation
  )
  select
    p_room_id,
    team_id,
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
    row_number() over (order by score desc, confidence_pct desc, balance desc, purse desc, team_id asc),
    jsonb_build_array(
      'Batting ' || batting || ' (20% weight)',
      'Bowling ' || bowling || ' (20% weight)',
      'Recent form ' || recent_form || ' (20% weight)',
      'Balance ' || balance || ' (25% weight)',
      'Depth ' || depth || ' (10% weight)',
      'Value ' || value_score || ' (5% weight)',
      case when confidence_pct < 100
        then 'Data confidence ' || confidence_pct || '% (missing stats use neutral prior 50, not 0)'
        else 'Data confidence 100%'
      end
    )
  from scored;
end;
$$;

-- ============================================================================
-- 11. RPC: GET ROOM STATE (includes rules, hostName, isPrivate, full results & 6 awards)
-- ============================================================================
create or replace function public.get_room_state(p_code text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_player jsonb;
  v_teams jsonb;
  v_results jsonb;
  v_awards jsonb;
  v_mine text;
  v_next integer := 0;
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

  if not public.is_room_member(v_room.id) and v_room.status <> 'waiting' then
    return jsonb_build_object('error', 'Not authorized to view this room');
  end if;

  select team_id into v_mine from public.room_teams
  where room_id = v_room.id and owner_id = v_uid;

  if v_room.status = 'live' and v_room.current_lot < coalesce(array_length(v_room.player_ids, 1), 0) then
    select jsonb_build_object(
      'id', p.id, 'name', p.name, 'role', p.role, 'overseas', p.overseas,
      'nationality', p.nationality, 'capped', p.capped,
      'base', p.base_price, 'rating', p.rating, 'verified', p.verified, 'photoUrl', p.photo_url
    ) into v_player
    from public.players p
    where p.id = v_room.player_ids[v_room.current_lot + 1];

    if v_player is not null then
      v_next := public.next_bid_amount_custom(
        v_room.leader_team, v_room.current_bid, (v_player->>'base')::integer,
        v_room.inc_under_100, v_room.inc_under_200, v_room.inc_under_500, v_room.inc_over_500
      );
    end if;
  end if;

  select jsonb_agg(
    jsonb_build_object(
      'id', rt.team_id, 'purse', rt.purse, 'taken', (rt.owner_id is not null), 'isMine', (rt.owner_id = v_uid),
      'squad', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', p.id, 'name', p.name, 'role', p.role, 'overseas', p.overseas,
            'nationality', p.nationality, 'base', p.base_price, 'rating', p.rating, 'price', sp.price
          ) order by sp.sold_at asc
        )
        from public.squad_players sp
        join public.players p on p.id = sp.player_id
        where sp.room_id = v_room.id and sp.team_id = rt.team_id
      ), '[]'::jsonb)
    ) order by rt.team_id
  ) into v_teams
  from public.room_teams rt
  where rt.room_id = v_room.id;

  if v_room.status = 'done' then
    select jsonb_agg(
      jsonb_build_object(
        'id', rr.team_id, 'score', rr.score, 'batting', rr.batting, 'bowling', rr.bowling,
        'recentForm', rr.recent_form, 'balance', rr.balance, 'depth', rr.depth, 'value', rr.value_score,
        'confidence', rr.confidence, 'squadCount', rr.squad_count, 'purse', rr.purse,
        'explanation', rr.explanation
      ) order by rr.rank_order asc
    ) into v_results
    from public.room_results rr
    where rr.room_id = v_room.id;

    select jsonb_build_object('key','bestSquad','title','Best Squad','teamId',team_id,'detail','Score ' || score || ' pts')
    into v_best_squad from public.room_results where room_id = v_room.id order by rank_order asc limit 1;

    select jsonb_build_object('key','bestBatting','title','Best Batting','teamId',team_id,'detail','Batting ' || batting)
    into v_best_bat from public.room_results where room_id = v_room.id order by batting desc, score desc, team_id asc limit 1;

    select jsonb_build_object('key','bestBowling','title','Best Bowling','teamId',team_id,'detail','Bowling ' || bowling)
    into v_best_bowl from public.room_results where room_id = v_room.id order by bowling desc, score desc, team_id asc limit 1;

    select jsonb_build_object('key','bestBalance','title','Best Balance','teamId',team_id,'detail','Balance ' || balance)
    into v_best_bal from public.room_results where room_id = v_room.id order by balance desc, score desc, team_id asc limit 1;

    select jsonb_build_object('key','costliestSigning','title','Costliest Signing','teamId',sp.team_id,'playerName',p.name,'detail',p.name || ' for ₹' || sp.price || 'L')
    into v_costliest from public.squad_players sp join public.players p on p.id = sp.player_id
    where sp.room_id = v_room.id order by sp.price desc, p.name asc limit 1;

    select jsonb_build_object('key','biggestBargain','title','Biggest Bargain','teamId',sp.team_id,'playerName',p.name,'detail',p.name || ' at ₹' || sp.price || 'L (rating ' || p.rating || ')')
    into v_bargain from public.squad_players sp join public.players p on p.id = sp.player_id
    where sp.room_id = v_room.id and p.rating is not null
    order by (greatest(p.base_price, p.rating * 6) - sp.price) desc, sp.price asc, p.name asc limit 1;

    v_awards := jsonb_build_array(
      coalesce(v_best_squad, jsonb_build_object('key','bestSquad','title','Best Squad','teamId',null,'detail','No teams')),
      coalesce(v_best_bat, jsonb_build_object('key','bestBatting','title','Best Batting','teamId',null,'detail','No teams')),
      coalesce(v_best_bowl, jsonb_build_object('key','bestBowling','title','Best Bowling','teamId',null,'detail','No teams')),
      coalesce(v_best_bal, jsonb_build_object('key','bestBalance','title','Best Balance','teamId',null,'detail','No teams')),
      coalesce(v_bargain, jsonb_build_object('key','biggestBargain','title','Biggest Bargain','teamId',null,'detail','Requires rated auction buys')),
      coalesce(v_costliest, jsonb_build_object('key','costliestSigning','title','Costliest Signing','teamId',null,'detail','No auction buys yet'))
    );
  end if;

  return jsonb_build_object(
    'error', null,
    'code', v_room.code,
    'mode', v_room.mode,
    'isPrivate', v_room.is_private,
    'hostName', v_room.host_name,
    'status', v_room.status,
    'isHost', (v_room.host_id = v_uid),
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
    'player', v_player,
    'bid', v_room.current_bid,
    'leader', v_room.leader_team,
    'next', v_next,
    'lotEndsAt', v_room.lot_ends_at,
    'serverNow', now(),
    'last', v_room.last_event,
    'teams', coalesce(v_teams, '[]'::jsonb),
    'results', v_results,
    'awards', v_awards
  );
end;
$$;
