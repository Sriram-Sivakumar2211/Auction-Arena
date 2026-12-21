-- Auction Arena: Supabase Free PostgreSQL Schema, RLS, RPCs & Realtime Broadcast
-- Run this in Supabase SQL Editor or via `supabase db push`

-- ============================================================================
-- 1. EXTENSIONS & HELPERS
-- ============================================================================
create extension if not exists "pgcrypto";

-- ============================================================================
-- 2. TABLES
-- ============================================================================

-- Master player pool (supports standard, 2027 replay, and mega auction modes)
create table if not exists public.players (
  id          bigserial primary key,
  name        text not null,
  role        text not null check (role in ('BAT', 'BOWL', 'AR', 'WK')),
  overseas    boolean not null default false,
  base_price  integer not null check (base_price > 0), -- in lakhs (₹L)
  rating      integer not null check (rating between 1 and 100),
  pool_type   text not null default 'mega' check (pool_type in ('standard', 'replay_2027', 'mega')),
  verified    boolean not null default false,
  photo_url   text,
  created_at  timestamptz not null default now()
);

create index if not exists idx_players_pool_type on public.players (pool_type, id);
create index if not exists idx_players_role on public.players (role);
create index if not exists idx_players_name_trgm on public.players (lower(name));

-- Auction rooms
create table if not exists public.rooms (
  id            uuid primary key default gen_random_uuid(),
  code          text unique not null check (char_length(code) = 6),
  host_id       uuid not null references auth.users (id) on delete cascade,
  mode          text not null default 'mega' check (mode in ('replay_2027', 'mega')),
  is_private    boolean not null default true,
  status        text not null default 'waiting' check (status in ('waiting', 'live', 'done')),
  purse_limit   integer not null default 12000, -- ₹120 Cr = 12000 L
  min_squad     integer not null default 18,
  max_squad     integer not null default 25,
  max_overseas  integer not null default 8,
  min_base      integer not null default 30,
  timer_ms      integer not null default 15000,
  extend_ms     integer not null default 5000,
  current_lot   integer not null default 0,
  current_bid   integer not null default 0,
  leader_team   text,
  lot_ends_at   timestamptz,
  last_event    text,
  player_ids    bigint[] not null default '{}',
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

create index if not exists idx_rooms_code on public.rooms (code);
create index if not exists idx_rooms_status on public.rooms (status);
create index if not exists idx_rooms_host on public.rooms (host_id);

-- Room membership & franchise selection
create table if not exists public.room_teams (
  id          uuid primary key default gen_random_uuid(),
  room_id     uuid not null references public.rooms (id) on delete cascade,
  team_id     text not null check (team_id in ('CSK','DC','GT','KKR','LSG','MI','PBKS','RR','RCB','SRH')),
  owner_id    uuid references auth.users (id) on delete set null,
  purse       integer not null default 12000 check (purse >= 0),
  created_at  timestamptz not null default now(),
  unique (room_id, team_id)
);

create index if not exists idx_room_teams_room on public.room_teams (room_id);
create index if not exists idx_room_teams_owner on public.room_teams (owner_id);

-- Sold players / squads
create table if not exists public.squad_players (
  id          uuid primary key default gen_random_uuid(),
  room_id     uuid not null references public.rooms (id) on delete cascade,
  team_id     text not null,
  player_id   bigint not null references public.players (id),
  price       integer not null check (price > 0),
  lot_index   integer not null,
  sold_at     timestamptz not null default now(),
  unique (room_id, player_id),
  foreign key (room_id, team_id) references public.room_teams (room_id, team_id) on delete cascade
);

create index if not exists idx_squad_players_room on public.squad_players (room_id, team_id);

-- Bid history (audit log)
create table if not exists public.bids (
  id          bigserial primary key,
  room_id     uuid not null references public.rooms (id) on delete cascade,
  lot_index   integer not null,
  player_id   bigint not null references public.players (id),
  team_id     text not null,
  user_id     uuid not null references auth.users (id),
  amount      integer not null check (amount > 0),
  created_at  timestamptz not null default now()
);

create index if not exists idx_bids_room_lot on public.bids (room_id, lot_index, created_at desc);

-- Persisted final rankings / results
create table if not exists public.room_results (
  id          uuid primary key default gen_random_uuid(),
  room_id     uuid not null references public.rooms (id) on delete cascade,
  team_id     text not null,
  score       numeric(5,1) not null,
  batting     integer not null,
  bowling     integer not null,
  balance     integer not null,
  depth       integer not null,
  purse       integer not null,
  rank_order  integer not null,
  computed_at timestamptz not null default now(),
  unique (room_id, team_id)
);

create index if not exists idx_room_results_room on public.room_results (room_id, rank_order);

-- ============================================================================
-- 3. SEED DEMO PLAYERS (60 rows, idempotent)
--    Replace or append with verified IPL 2027 data via SQL or admin script.
-- ============================================================================
insert into public.players (id, name, role, overseas, base_price, rating, pool_type, verified)
select
  i,
  'Demo Player ' || i,
  (array['BAT','BOWL','AR','BOWL','BAT','WK'])[((i - 1) % 6) + 1],
  ((i - 1) % 4 = 0),
  (array[200,100,50,30])[((i - 1) % 4) + 1],
  50 + (((i - 1) * 37) % 46),
  'mega',
  false
from generate_series(1, 60) as s(i)
on conflict (id) do nothing;

-- Sync sequence after explicit inserts
select setval('public.players_id_seq', greatest((select coalesce(max(id), 1) from public.players), 60));

-- ============================================================================
-- 4. HELPER FUNCTIONS
-- ============================================================================

-- Next valid bid increment (mirrors engine.ts)
create or replace function public.next_bid_amount(
  p_leader text,
  p_current_bid integer,
  p_base_price integer
) returns integer language sql immutable as $$
  select case
    when p_leader is null then p_base_price
    when p_current_bid < 100 then p_current_bid + 5
    when p_current_bid < 200 then p_current_bid + 10
    when p_current_bid < 500 then p_current_bid + 20
    else p_current_bid + 25
  end;
$$;

-- Check if current user is a member (owner of a team or host) of a room
create or replace function public.is_room_member(p_room_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.rooms r
    where r.id = p_room_id and r.host_id = auth.uid()
  ) or exists (
    select 1 from public.room_teams rt
    where rt.room_id = p_room_id and rt.owner_id = auth.uid()
  );
$$;

-- ============================================================================
-- 5. ROW LEVEL SECURITY (RLS)
-- ============================================================================
alter table public.players enable row level security;
alter table public.rooms enable row level security;
alter table public.room_teams enable row level security;
alter table public.squad_players enable row level security;
alter table public.bids enable row level security;
alter table public.room_results enable row level security;

-- Players: readable by any authenticated user
drop policy if exists "players_select_authenticated" on public.players;
create policy "players_select_authenticated"
  on public.players for select to authenticated using (true);

-- Rooms: visible to host, room members, or waiting public rooms
drop policy if exists "rooms_select_member_or_waiting" on public.rooms;
create policy "rooms_select_member_or_waiting"
  on public.rooms for select to authenticated
  using (
    host_id = auth.uid()
    or public.is_room_member(id)
    or (status = 'waiting' and is_private = false)
  );

-- Room mutations happen exclusively via SECURITY DEFINER RPCs
-- (no direct insert/update/delete policies for authenticated users)

-- Room teams: visible to room members
drop policy if exists "room_teams_select_member" on public.room_teams;
create policy "room_teams_select_member"
  on public.room_teams for select to authenticated
  using (public.is_room_member(room_id));

-- Squad players: visible to room members
drop policy if exists "squad_players_select_member" on public.squad_players;
create policy "squad_players_select_member"
  on public.squad_players for select to authenticated
  using (public.is_room_member(room_id));

-- Bids: visible to room members
drop policy if exists "bids_select_member" on public.bids;
create policy "bids_select_member"
  on public.bids for select to authenticated
  using (public.is_room_member(room_id));

-- Results: visible to room members
drop policy if exists "room_results_select_member" on public.room_results;
create policy "room_results_select_member"
  on public.room_results for select to authenticated
  using (public.is_room_member(room_id));

-- Private Realtime Broadcast authorization (realtime.messages)
-- Channel naming convention: room:<code>
-- Only authenticated users who are members of that room can join/receive.
drop policy if exists "realtime_room_read" on realtime.messages;
create policy "realtime_room_read"
  on realtime.messages for select to authenticated
  using (
    realtime.topic() like 'room:%'
    and exists (
      select 1 from public.rooms r
      where r.code = substring(realtime.topic() from 6)
        and (
          r.host_id = auth.uid()
          or exists (
            select 1 from public.room_teams rt
            where rt.room_id = r.id and rt.owner_id = auth.uid()
          )
        )
    )
  );

drop policy if exists "realtime_room_write" on realtime.messages;
create policy "realtime_room_write"
  on realtime.messages for insert to authenticated
  with check (
    realtime.topic() like 'room:%'
    and exists (
      select 1 from public.rooms r
      where r.code = substring(realtime.topic() from 6)
        and (
          r.host_id = auth.uid()
          or exists (
            select 1 from public.room_teams rt
            where rt.room_id = r.id and rt.owner_id = auth.uid()
          )
        )
    )
  );

-- ============================================================================
-- 6. DATABASE-TRIGGERED REALTIME BROADCAST
--    Emits a single compact broadcast event on committed room changes.
-- ============================================================================
create or replace function public.broadcast_room_change()
returns trigger language plpgsql security definer set search_path = public, realtime as $$
declare
  v_code text;
begin
  if tg_table_name = 'rooms' then
    v_code := new.code;
  else
    select code into v_code from public.rooms where id = new.room_id;
  end if;

  if v_code is not null then
    perform realtime.send(
      jsonb_build_object(
        'event', 'state_changed',
        'table', tg_table_name,
        'code', v_code,
        'ts', extract(epoch from now()) * 1000
      ),
      'state_changed',
      'room:' || v_code,
      true -- private channel
    );
  end if;

  return new;
end;
$$;

drop trigger if exists trg_rooms_broadcast on public.rooms;
create trigger trg_rooms_broadcast
  after update on public.rooms
  for each row
  execute function public.broadcast_room_change();

drop trigger if exists trg_room_teams_broadcast on public.room_teams;
create trigger trg_room_teams_broadcast
  after update on public.room_teams
  for each row
  when (old.owner_id is distinct from new.owner_id or old.purse is distinct from new.purse)
  execute function public.broadcast_room_change();

-- ============================================================================
-- 7. RPC: CREATE ROOM
-- ============================================================================
create or replace function public.create_room(
  p_mode text default 'mega',
  p_is_private boolean default true
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_code text;
  v_room_id uuid;
  v_player_ids bigint[];
  v_team text;
  v_purse integer;
  v_teams text[] := array['CSK','DC','GT','KKR','LSG','MI','PBKS','RR','RCB','SRH'];
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  if p_mode not in ('replay_2027', 'mega') then
    return jsonb_build_object('error', 'Invalid auction mode');
  end if;

  -- Generate unique 6-digit code
  loop
    v_code := lpad(floor(random() * 900000 + 100000)::text, 6, '0');
    exit when not exists (select 1 from public.rooms where code = v_code);
  end loop;

  -- Mega auction uses full pool; replay_2027 uses replay_2027 pool if present, else mega
  select array_agg(id order by id) into v_player_ids
  from public.players
  where pool_type = p_mode;

  if v_player_ids is null or array_length(v_player_ids, 1) = 0 then
    select array_agg(id order by id) into v_player_ids
    from public.players
    where pool_type = 'mega';
  end if;

  v_purse := case when p_mode = 'replay_2027' then 12000 else 12000 end;

  insert into public.rooms (code, host_id, mode, is_private, purse_limit, player_ids)
  values (v_code, v_uid, p_mode, p_is_private, v_purse, coalesce(v_player_ids, '{}'))
  returning id into v_room_id;

  foreach v_team in array v_teams loop
    insert into public.room_teams (room_id, team_id, purse)
    values (v_room_id, v_team, v_purse);
  end loop;

  return jsonb_build_object('error', null, 'code', v_code, 'room_id', v_room_id);
end;
$$;

-- ============================================================================
-- 8. RPC: JOIN ROOM (lookup by code, enforces waiting/existing-member rule)
-- ============================================================================
create or replace function public.join_room(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_is_member boolean;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code);
  if not found then
    return jsonb_build_object('error', 'No room with that code');
  end if;

  v_is_member := v_room.host_id = v_uid or exists (
    select 1 from public.room_teams where room_id = v_room.id and owner_id = v_uid
  );

  if v_room.status <> 'waiting' and not v_is_member then
    return jsonb_build_object('error', 'Auction already started');
  end if;

  return jsonb_build_object('error', null, 'code', v_room.code, 'room_id', v_room.id);
end;
$$;

-- ============================================================================
-- 9. RPC: PICK FRANCHISE (row-locked, atomic swap)
-- ============================================================================
create or replace function public.pick_team(p_code text, p_team_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_team public.room_teams%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found then
    return jsonb_build_object('error', 'No room with that code');
  end if;
  if v_room.status <> 'waiting' then
    return jsonb_build_object('error', 'Cannot pick now');
  end if;

  select * into v_team from public.room_teams
  where room_id = v_room.id and team_id = upper(trim(p_team_id)) for update;
  if not found then
    return jsonb_build_object('error', 'Invalid franchise');
  end if;

  if v_team.owner_id is not null and v_team.owner_id <> v_uid then
    return jsonb_build_object('error', 'Franchise taken');
  end if;

  -- Release any previously held franchise by this user in this room
  update public.room_teams
  set owner_id = null
  where room_id = v_room.id and owner_id = v_uid and team_id <> v_team.team_id;

  update public.room_teams
  set owner_id = v_uid
  where id = v_team.id;

  return jsonb_build_object('error', null, 'mine', v_team.team_id);
end;
$$;

-- ============================================================================
-- 10. RPC: START AUCTION (host only, >= 2 franchises)
-- ============================================================================
create or replace function public.start_auction(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_taken integer;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid or v_room.status <> 'waiting' then
    return jsonb_build_object('error', 'Only the host can start');
  end if;

  select count(*) into v_taken from public.room_teams
  where room_id = v_room.id and owner_id is not null;

  if v_taken < 2 then
    return jsonb_build_object('error', 'Two franchises are needed');
  end if;

  update public.rooms
  set
    status = 'live',
    current_lot = 0,
    current_bid = 0,
    leader_team = null,
    lot_ends_at = now() + (v_room.timer_ms || ' milliseconds')::interval,
    last_event = 'Auction started!',
    updated_at = now()
  where id = v_room.id;

  return jsonb_build_object('error', null);
end;
$$;

-- ============================================================================
-- 11. RPC: PLACE BID (transactional, row-locked, authoritative validation)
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

  -- Row-level lock on room prevents simultaneous conflicting bids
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

  v_expected := public.next_bid_amount(v_room.leader_team, v_room.current_bid, v_player.base_price);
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

  -- Extend deadline if within extend window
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
    updated_at = v_now
  where id = v_room.id;

  return jsonb_build_object('error', null, 'bid', p_amount, 'leader', v_team.team_id, 'lot_ends_at', v_new_ends_at);
end;
$$;

-- ============================================================================
-- 12. RPC: COMPUTE & PERSIST RANKINGS
-- ============================================================================
create or replace function public.compute_room_results(p_room_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.room_results where room_id = p_room_id;

  with team_scores as (
    select
      rt.team_id,
      rt.purse,
      coalesce((
        select avg(rating) from (
          select p.rating
          from public.squad_players sp
          join public.players p on p.id = sp.player_id
          where sp.room_id = p_room_id and sp.team_id = rt.team_id
            and p.role in ('BAT','WK','AR')
          order by p.rating desc limit 5
        ) b
      ), 0) * (least((
        select count(*)
        from public.squad_players sp
        join public.players p on p.id = sp.player_id
        where sp.room_id = p_room_id and sp.team_id = rt.team_id
          and p.role in ('BAT','WK','AR')
      ), 5)::numeric / 5.0) as batting_raw,
      coalesce((
        select avg(rating) from (
          select p.rating
          from public.squad_players sp
          join public.players p on p.id = sp.player_id
          where sp.room_id = p_room_id and sp.team_id = rt.team_id
            and p.role in ('BOWL','AR')
          order by p.rating desc limit 5
        ) bw
      ), 0) * (least((
        select count(*)
        from public.squad_players sp
        join public.players p on p.id = sp.player_id
        where sp.room_id = p_room_id and sp.team_id = rt.team_id
          and p.role in ('BOWL','AR')
      ), 5)::numeric / 5.0) as bowling_raw,
      (
        least((select count(*) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role = 'WK'), 2) +
        least((select count(*) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role = 'BAT'), 5) +
        least((select count(*) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role = 'AR'), 3) +
        least((select count(*) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role = 'BOWL'), 6)
      )::numeric / 16.0 * 100.0 as balance_raw,
      coalesce((
        select sum(rating) from (
          select p.rating
          from public.squad_players sp
          join public.players p on p.id = sp.player_id
          where sp.room_id = p_room_id and sp.team_id = rt.team_id
          order by p.rating desc offset 11 limit 7
        ) d
      ), 0)::numeric / 7.0 as depth_raw
    from public.room_teams rt
    where rt.room_id = p_room_id
  ),
  ranked as (
    select
      team_id,
      round((0.3 * batting_raw + 0.3 * bowling_raw + 0.3 * balance_raw + 0.1 * depth_raw)::numeric, 1) as score,
      round(batting_raw)::integer as batting,
      round(bowling_raw)::integer as bowling,
      round(balance_raw)::integer as balance,
      round(depth_raw)::integer as depth,
      purse
    from team_scores
  )
  insert into public.room_results (room_id, team_id, score, batting, bowling, balance, depth, purse, rank_order)
  select
    p_room_id,
    team_id,
    score,
    batting,
    bowling,
    balance,
    depth,
    purse,
    row_number() over (order by score desc, purse desc, team_id asc)
  from ranked;
end;
$$;

-- ============================================================================
-- 13. RPC: FINALIZE CURRENT LOT (callable by any room member once deadline passed)
--     Safe under concurrency via FOR UPDATE row lock.
-- ============================================================================
create or replace function public.finalize_lot(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_player public.players%rowtype;
  v_now timestamptz := now();
  v_msg text;
  v_next_lot integer;
  v_total integer;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found then
    return jsonb_build_object('error', 'Room not found');
  end if;

  if not public.is_room_member(v_room.id) then
    return jsonb_build_object('error', 'Not authorized');
  end if;

  if v_room.status <> 'live' then
    return jsonb_build_object('error', null, 'status', v_room.status);
  end if;

  if v_room.lot_ends_at is null or v_now < v_room.lot_ends_at then
    return jsonb_build_object('error', null, 'status', 'still_open');
  end if;

  select * into v_player from public.players
  where id = v_room.player_ids[v_room.current_lot + 1];

  if v_room.leader_team is not null and v_player.id is not null then
    update public.room_teams
    set purse = purse - v_room.current_bid
    where room_id = v_room.id and team_id = v_room.leader_team;

    insert into public.squad_players (room_id, team_id, player_id, price, lot_index)
    values (v_room.id, v_room.leader_team, v_player.id, v_room.current_bid, v_room.current_lot)
    on conflict (room_id, player_id) do nothing;

    v_msg := 'SOLD: ' || v_player.name || ' to ' || v_room.leader_team || ' for ₹' || v_room.current_bid || 'L';
  else
    v_msg := 'UNSOLD: ' || coalesce(v_player.name, 'Player');
  end if;

  v_next_lot := v_room.current_lot + 1;
  v_total := coalesce(array_length(v_room.player_ids, 1), 0);

  if v_next_lot >= v_total then
    update public.rooms
    set
      status = 'done',
      current_lot = v_next_lot,
      current_bid = 0,
      leader_team = null,
      lot_ends_at = null,
      last_event = v_msg,
      updated_at = v_now
    where id = v_room.id;

    perform public.compute_room_results(v_room.id);
  else
    update public.rooms
    set
      current_lot = v_next_lot,
      current_bid = 0,
      leader_team = null,
      lot_ends_at = v_now + (v_room.timer_ms || ' milliseconds')::interval,
      last_event = v_msg,
      updated_at = v_now
    where id = v_room.id;
  end if;

  return jsonb_build_object('error', null, 'message', v_msg);
end;
$$;

-- ============================================================================
-- 14. RPC: END AUCTION (host only)
-- ============================================================================
create or replace function public.end_auction(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found or v_room.host_id <> v_uid or v_room.status <> 'live' then
    return jsonb_build_object('error', 'Only the host can end');
  end if;

  update public.rooms
  set
    status = 'done',
    lot_ends_at = null,
    last_event = 'Auction ended by host',
    updated_at = now()
  where id = v_room.id;

  perform public.compute_room_results(v_room.id);

  return jsonb_build_object('error', null);
end;
$$;

-- ============================================================================
-- 15. RPC: GET ROOM STATE (single compact snapshot for reconnect sync)
-- ============================================================================
create or replace function public.get_room_state(p_code text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_player jsonb;
  v_teams jsonb;
  v_results jsonb;
  v_mine text;
  v_next integer := 0;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code);
  if not found then
    return jsonb_build_object('error', 'No room with that code');
  end if;

  if not public.is_room_member(v_room.id) and not (v_room.status = 'waiting' and v_room.is_private = false) then
    return jsonb_build_object('error', 'Not authorized to view this room');
  end if;

  select team_id into v_mine from public.room_teams
  where room_id = v_room.id and owner_id = v_uid;

  if v_room.status = 'live' and v_room.current_lot < coalesce(array_length(v_room.player_ids, 1), 0) then
    select jsonb_build_object(
      'id', p.id,
      'name', p.name,
      'role', p.role,
      'overseas', p.overseas,
      'base', p.base_price,
      'rating', p.rating,
      'verified', p.verified,
      'photoUrl', p.photo_url
    ) into v_player
    from public.players p
    where p.id = v_room.player_ids[v_room.current_lot + 1];

    if v_player is not null then
      v_next := public.next_bid_amount(v_room.leader_team, v_room.current_bid, (v_player->>'base')::integer);
    end if;
  end if;

  select jsonb_agg(
    jsonb_build_object(
      'id', rt.team_id,
      'purse', rt.purse,
      'taken', (rt.owner_id is not null),
      'isMine', (rt.owner_id = v_uid),
      'squad', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', p.id,
            'name', p.name,
            'role', p.role,
            'overseas', p.overseas,
            'base', p.base_price,
            'rating', p.rating,
            'price', sp.price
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
        'id', rr.team_id,
        'score', rr.score,
        'batting', rr.batting,
        'bowling', rr.bowling,
        'balance', rr.balance,
        'depth', rr.depth,
        'purse', rr.purse
      ) order by rr.rank_order asc
    ) into v_results
    from public.room_results rr
    where rr.room_id = v_room.id;
  end if;

  return jsonb_build_object(
    'error', null,
    'code', v_room.code,
    'mode', v_room.mode,
    'status', v_room.status,
    'isHost', (v_room.host_id = v_uid),
    'mine', v_mine,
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
    'results', v_results
  );
end;
$$;
