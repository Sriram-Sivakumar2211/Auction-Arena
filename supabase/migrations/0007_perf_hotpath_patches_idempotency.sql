-- Auction Arena: Migration 0007 — Performance Hot Path, Composite Indexes,
-- Idempotency Keys, Single-Event Compact Broadcasts & Split State RPCs
-- Safe on live DB (idempotent DDL, create or replace, never edits 0001-0006).

-- ============================================================================
-- 1. ADDITIVE COLUMNS, COUNTERS & IDEMPOTENCY TABLE
-- ============================================================================
alter table public.room_teams add column if not exists squad_count integer not null default 0;
alter table public.room_teams add column if not exists overseas_count integer not null default 0;

-- Idempotency cache for client-supplied bid request IDs (prevents double-submit on retries)
create table if not exists public.bid_requests (
  room_id     uuid not null references public.rooms (id) on delete cascade,
  user_id     uuid not null references auth.users (id) on delete cascade,
  request_id  text not null,
  lot_index   integer not null,
  response    jsonb not null,
  created_at  timestamptz not null default now(),
  primary key (room_id, user_id, request_id)
);

alter table public.bid_requests enable row level security;
-- Zero direct client policies: accessed strictly inside place_bid SECURITY DEFINER

-- Backfill team counters safely for any pre-existing live/waiting rooms
update public.room_teams rt
set
  squad_count = coalesce((
    select count(*)::integer from public.squad_players sp
    where sp.room_id = rt.room_id and sp.team_id = rt.team_id
  ), 0),
  overseas_count = coalesce((
    select count(*)::integer from public.squad_players sp
    join public.players p on p.id = sp.player_id
    where sp.room_id = rt.room_id and sp.team_id = rt.team_id and p.overseas = true
  ), 0);

-- Maintain squad_count and overseas_count automatically via lightweight row trigger
create or replace function public.maintain_team_counters()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_overseas boolean := false;
begin
  if tg_op = 'INSERT' then
    select overseas into v_overseas from public.players where id = new.player_id;
    update public.room_teams
    set
      squad_count = squad_count + 1,
      overseas_count = overseas_count + case when coalesce(v_overseas, false) then 1 else 0 end
    where room_id = new.room_id and team_id = new.team_id;
    return new;
  elsif tg_op = 'DELETE' then
    select overseas into v_overseas from public.players where id = old.player_id;
    update public.room_teams
    set
      squad_count = greatest(0, squad_count - 1),
      overseas_count = greatest(0, overseas_count - case when coalesce(v_overseas, false) then 1 else 0 end)
    where room_id = old.room_id and team_id = old.team_id;
    return old;
  end if;
  return null;
end;
$$;

drop trigger if exists trg_squad_players_counters on public.squad_players;
create trigger trg_squad_players_counters
  after insert or delete on public.squad_players
  for each row execute function public.maintain_team_counters();

-- ============================================================================
-- 2. HOT-PATH COMPOSITE & PARTIAL INDEXES
-- ============================================================================
create index if not exists idx_room_teams_room_owner
  on public.room_teams (room_id, owner_id)
  where owner_id is not null;

create index if not exists idx_rooms_live_expiry
  on public.rooms (lot_ends_at)
  where status = 'live' and is_paused = false and lot_ends_at is not null;

create index if not exists idx_bids_room_lot_id
  on public.bids (room_id, lot_index, id desc);

create index if not exists idx_squad_players_room_sold
  on public.squad_players (room_id, is_retained, sold_at desc);

create index if not exists idx_room_members_active
  on public.room_members (room_id, user_id)
  where kicked = false;

create index if not exists idx_room_members_kicked
  on public.room_members (room_id, user_id)
  where kicked = true;

-- Optimize RLS helper functions to hit partial indexes cleanly
create or replace function public.is_kicked_from_room(p_room_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.room_members rm
    where rm.room_id = p_room_id and rm.user_id = auth.uid() and rm.kicked = true
  );
$$;

create or replace function public.is_room_participant(p_room_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select not public.is_kicked_from_room(p_room_id) and (
    exists (select 1 from public.rooms r where r.id = p_room_id and r.host_id = auth.uid())
    or exists (select 1 from public.room_teams rt where rt.room_id = p_room_id and rt.owner_id = auth.uid())
    or exists (select 1 from public.room_members rm where rm.room_id = p_room_id and rm.user_id = auth.uid() and rm.kicked = false)
  );
$$;

-- ============================================================================
-- 3. SINGLE-EVENT REALTIME BROADCAST SUPPRESSION & COMPACT SYSTEM MESSAGES
-- ============================================================================
create or replace function public.broadcast_room_change()
returns trigger language plpgsql security definer set search_path = public, realtime as $$
declare
  v_code text;
  v_seq integer;
begin
  -- RPCs on hot paths set app.skip_broadcast='1' and emit a single rich patch
  if coalesce(current_setting('app.skip_broadcast', true), '') = '1' then
    return new;
  end if;

  if tg_table_name = 'rooms' then
    v_code := new.code;
    v_seq := new.bid_seq;
  else
    select code, bid_seq into v_code, v_seq from public.rooms where id = new.room_id;
  end if;

  if v_code is not null then
    perform realtime.send(
      jsonb_build_object(
        'event', 'state_changed',
        'table', tg_table_name,
        'code', v_code,
        'bidSeq', v_seq,
        'ts', extract(epoch from now()) * 1000
      ),
      'state_changed',
      'room:' || v_code,
      true
    );
  end if;

  return new;
exception when others then
  return new;
end;
$$;

-- Keep legacy 6-arg overload removed cleanly or replace with default p_broadcast = true
drop function if exists public.append_system_message(uuid, text, text, text, jsonb, integer);

create or replace function public.append_system_message(
  p_room_id uuid,
  p_room_code text,
  p_type text,
  p_text text,
  p_meta jsonb default null,
  p_collapse_lot integer default null,
  p_broadcast boolean default true
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_msg public.room_messages%rowtype;
  v_clean text := left(public.normalize_text(p_text), 200);
  v_replaced boolean := false;
  v_payload jsonb;
begin
  if v_clean = '' then
    v_clean := '...';
  end if;

  if p_type = 'bid' and p_collapse_lot is not null then
    select * into v_msg
    from public.room_messages
    where room_id = p_room_id
    order by id desc
    limit 1;

    if found and v_msg.kind = 'system' and v_msg.message_type = 'bid'
       and (v_msg.meta->>'lot')::integer = p_collapse_lot then
      update public.room_messages
      set text = v_clean, meta = p_meta, created_at = now()
      where id = v_msg.id
      returning * into v_msg;
      v_replaced := true;
    end if;
  end if;

  if not v_replaced then
    insert into public.room_messages (room_id, kind, user_id, sender_name, message_type, text, meta)
    values (p_room_id, 'system', null, 'System', p_type, v_clean, p_meta)
    returning * into v_msg;
  end if;

  v_payload := jsonb_build_object(
    'replaced', v_replaced,
    'message', jsonb_build_object(
      'id', v_msg.id, 'kind', v_msg.kind, 'userId', null,
      'senderName', v_msg.sender_name, 'messageType', v_msg.message_type,
      'text', v_msg.text, 'meta', v_msg.meta, 'createdAt', v_msg.created_at
    )
  );

  if p_broadcast then
    perform public.emit_room_event(p_room_code, 'chat_message', v_payload);
  end if;

  return v_payload;
end;
$$;

-- ============================================================================
-- 4. HOT-PATH TEAM INELIGIBILITY (ZERO JOINS — READS MAINTAINED COUNTERS!)
-- ============================================================================
create or replace function public.team_ineligible_reason(
  p_room public.rooms,
  p_team public.room_teams,
  p_player public.players
) returns text language sql stable security definer set search_path = public as $$
  select case
    when p_team.owner_id is null then 'Unclaimed franchise'
    when p_team.squad_count >= p_room.max_squad then 'Squad full'
    when p_player.overseas and p_team.overseas_count >= p_room.max_overseas then 'Overseas limit reached'
    when p_team.purse - public.next_bid_amount_custom(
      p_room.leader_team, p_room.current_bid, p_player.base_price,
      p_room.inc_under_100, p_room.inc_under_200, p_room.inc_under_500, p_room.inc_over_500
    ) < greatest(0, p_room.min_squad - p_team.squad_count - 1) * p_room.min_base
      then 'Insufficient purse for next bid'
    else null
  end;
$$;

-- ============================================================================
-- 5. OPTIMIZED PLACE_BID (ONE LOCK, ZERO JOINS, IDEMPOTENCY KEY, 1 BROADCAST)
--    Policy: First bid committed under room row lock wins. Stale/losing bids
--    immediately receive explicit "Outbid, price is now X" WITH fresh state!
-- ============================================================================
drop function if exists public.place_bid(text, integer);

create or replace function public.place_bid(
  p_code text,
  p_amount integer,
  p_request_id text default null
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
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  -- Lock strictly the room row via idx_rooms_code
  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found then
    return jsonb_build_object('error', 'Room not found.');
  end if;

  -- Return cached response immediately if this request_id was already processed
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

  -- Explicit conflict resolution policy: outbid callers get fresh state without another RPC
  if p_amount <> v_expected then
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

  -- Validate against cached counters (zero joins!)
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

  -- Lightweight per-user anti-spam cooldown (checked AFTER validating room state so outbid traffic avoids unnecessary writes)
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

  -- Suppress raw trigger broadcast so we emit exactly ONE compact lot_patch event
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
    v_team.team_id || ' (' || v_name || ') bids ' || public.format_money(p_amount) || ' on ' || v_player.name,
    jsonb_build_object('lot', v_room.current_lot, 'teamId', v_team.team_id, 'amount', p_amount),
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
-- 6. SINGLE-EVENT LOT CLOSE (1 BROADCAST PER SALE/SKIP INSTEAD OF 3-4!)
--    Computes results strictly once when the auction finishes.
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

    -- Refresh v_sold_team counters after squad_players counter trigger ran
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
  elsif p_reason = 'skip' or p_reason = 'all_out' then
    v_msg := 'UNSOLD: ' || coalesce(v_player.name, 'Player') || ' (skipped, nobody interested)';
    v_c1 := public.append_system_message(
      p_room.id, p_room.code, 'unsold', v_msg,
      jsonb_build_object('lot', p_room.current_lot, 'playerName', coalesce(v_player.name, 'Player'), 'skipped', true),
      null, false
    );
    v_chat_msgs := v_chat_msgs || jsonb_build_array(v_c1->'message');
  else
    v_msg := 'UNSOLD: ' || coalesce(v_player.name, 'Player');
    v_c1 := public.append_system_message(
      p_room.id, p_room.code, 'unsold', v_msg,
      jsonb_build_object('lot', p_room.current_lot, 'playerName', coalesce(v_player.name, 'Player')),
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
      bid_seq = v_new_seq, updated_at = v_now, last_activity_at = v_now
    where id = p_room.id;

    perform public.compute_room_results(p_room.id);
    delete from public.bid_requests where room_id = p_room.id;

    v_c2 := public.append_system_message(p_room.id, p_room.code, 'finished', 'Auction finished! Final rankings are ready.', null, null, false);
    v_chat_msgs := v_chat_msgs || jsonb_build_array(v_c2->'message');

    perform public.emit_room_event(p_room.code, 'lot_closed', jsonb_build_object(
      'status', 'done', 'lot', v_next_lot, 'last', v_msg, 'bidSeq', v_new_seq,
      'soldTeam', case when v_sold_team.id is not null then jsonb_build_object(
        'id', v_sold_team.team_id, 'purse', v_sold_team.purse,
        'squadCount', v_sold_team.squad_count, 'overseasCount', v_sold_team.overseas_count
      ) else null end,
      'saleEntry', v_sale_entry,
      'chatMessages', v_chat_msgs,
      'serverNow', v_now
    ));

    return jsonb_build_object('error', null, 'message', v_msg, 'status', 'done', 'closed', true, 'bidSeq', v_new_seq);
  end if;

  v_new_ends_at := v_now + (p_room.timer_ms || ' milliseconds')::interval;

  update public.rooms
  set
    current_lot = v_next_lot, is_paused = false, paused_remaining_ms = null,
    current_bid = 0, leader_team = null, opted_out_teams = '{}',
    lot_ends_at = v_new_ends_at, last_event = v_msg,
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
    'closed', true, 'nextLot', v_next_lot, 'bidSeq', v_new_seq
  );
end;
$$;

-- ============================================================================
-- 7. COMPACT PATCH FOR MARK_NOT_INTERESTED, PAUSE, RESUME
-- ============================================================================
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
  v_new_seq integer;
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
    return jsonb_build_object('error', null, 'optedOutTeams', v_room.opted_out_teams);
  end if;

  perform set_config('app.skip_broadcast', '1', true);
  v_opted := array_append(v_room.opted_out_teams, v_team.team_id);
  v_new_seq := v_room.bid_seq + 1;

  update public.rooms
  set opted_out_teams = v_opted, bid_seq = v_new_seq, updated_at = now(), last_activity_at = now()
  where id = v_room.id
  returning * into v_room;

  select * into v_player from public.players where id = v_room.player_ids[v_room.current_lot + 1];

  for v_other in
    select * from public.room_teams
    where room_id = v_room.id and owner_id is not null
  loop
    if v_room.leader_team is not null and v_other.team_id = v_room.leader_team then continue; end if;
    if v_other.team_id = any(v_room.opted_out_teams) then continue; end if;
    if v_player.id is not null and public.team_ineligible_reason(v_room, v_other, v_player) is null then
      v_active_remaining := v_active_remaining + 1;
    end if;
  end loop;

  if v_active_remaining = 0 then
    if v_room.leader_team is not null then
      return public.close_current_lot_internal(v_room, 'timer');
    else
      return public.close_current_lot_internal(v_room, 'all_out');
    end if;
  end if;

  perform public.emit_room_event(v_room.code, 'optout_patch', jsonb_build_object(
    'bidSeq', v_new_seq,
    'optedOutTeams', v_opted
  ));

  return jsonb_build_object('error', null, 'optedOut', v_opted, 'bidSeq', v_new_seq, 'closed', false);
end;
$$;

-- ============================================================================
-- 8. SPLIT STATE RPCs:
--    1) get_room_static_state(p_code)  — cached once per room (rules, stripped sets, upcoming)
--    2) get_room_dynamic_state(p_code) — ultra-small (~2-4 KB) live/reconnect sync
--    3) get_team_squad(p_code, p_team_id, p_offset, p_limit) — lazy paginated squad load
-- ============================================================================
create or replace function public.get_room_static_state(p_code text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_sets jsonb;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code);
  if not found then
    return jsonb_build_object('error', 'No room found with that code.');
  end if;
  if public.is_kicked_from_room(v_room.id) then
    return jsonb_build_object('error', 'You were removed from this room by the host and cannot rejoin.', 'kicked', true);
  end if;

  -- Strip bulky playerIds from playerSets so static payload stays < 4 KB even with 129 sets
  select coalesce(jsonb_agg(elem - 'playerIds'), '[]'::jsonb)
  into v_sets
  from jsonb_array_elements(coalesce(v_room.player_sets, '[]'::jsonb)) as elem;

  return jsonb_build_object(
    'error', null,
    'code', v_room.code,
    'roomName', v_room.room_name,
    'mode', v_room.mode,
    'total', coalesce(array_length(v_room.player_ids, 1), 0),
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
    'playerSets', v_sets
  );
end;
$$;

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
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code);
  if not found then
    return jsonb_build_object('error', 'No room found with that code.');
  end if;
  if public.is_kicked_from_room(v_room.id) then
    return jsonb_build_object('error', 'You were removed from this room by the host and cannot rejoin.', 'kicked', true);
  end if;
  if not public.is_room_participant(v_room.id) and v_room.status <> 'waiting' and v_room.status <> 'done' then
    return jsonb_build_object('error', 'Not authorized to view this room.');
  end if;

  select role into v_my_role from public.room_members where room_id = v_room.id and user_id = v_uid;
  v_my_role := coalesce(v_my_role, 'player');

  select team_id, is_ready into v_mine, v_my_ready
  from public.room_teams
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

    -- Next 4 upcoming players preview (instead of shipping all 295+ players)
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

  -- Compact teams list (purse + counts only, no full 181-player stats payloads!)
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', rt.team_id,
      'purse', rt.purse,
      'taken', (rt.owner_id is not null),
      'isMine', (rt.owner_id = v_uid),
      'ownerId', rt.owner_id,
      'ownerName', case when rt.owner_id is not null then public.get_display_name(rt.owner_id) else null end,
      'isReady', rt.is_ready,
      'optedOut', (rt.team_id = any(v_room.opted_out_teams)),
      'squadCount', rt.squad_count,
      'overseasCount', rt.overseas_count
    ) order by rt.team_id
  ), '[]'::jsonb) into v_teams
  from public.room_teams rt
  where rt.room_id = v_room.id;

  if p_include_my_squad and v_mine is not null then
    select coalesce(jsonb_agg(
      jsonb_build_object(
        'id', p.id, 'name', p.name, 'role', p.role, 'overseas', p.overseas,
        'nationality', p.nationality, 'base', p.base_price, 'rating', p.rating,
        'confidence', p.confidence, 'price', sp.price, 'isRetained', sp.is_retained,
        'economy', case when p.stats is not null and (p.stats->>'economy') is not null then (p.stats->>'economy')::numeric else null end
      ) order by sp.is_retained desc, sp.sold_at desc, p.name asc
    ), '[]'::jsonb) into v_my_squad
    from public.squad_players sp
    join public.players p on p.id = sp.player_id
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
    from public.room_members rm
    where rm.room_id = v_room.id and rm.kicked = false and rm.role = 'player';

    select coalesce(jsonb_agg(jsonb_build_object(
      'userId', rm.user_id, 'displayName', public.get_display_name(rm.user_id),
      'role', rm.role, 'teamId', null, 'isReady', false, 'isHost', false
    ) order by rm.joined_at asc), '[]'::jsonb) into v_spectators
    from public.room_members rm
    where rm.room_id = v_room.id and rm.kicked = false and rm.role = 'spectator';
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
    'lot', v_room.current_lot,
    'total', coalesce(array_length(v_room.player_ids, 1), 0),
    'currentSet', v_current_set,
    'upcomingPlayers', v_upcoming,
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
    'teams', v_teams,
    'mySquad', v_my_squad,
    'members', v_members,
    'spectators', v_spectators,
    'lotBids', v_lot_bids,
    'salesLog', v_sales_log,
    'results', v_results,
    'unclaimedResults', v_unclaimed_results,
    'awards', v_awards
  );
end;
$$;

create or replace function public.get_team_squad(
  p_code text,
  p_team_id text,
  p_offset integer default 0,
  p_limit integer default 50
) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_items jsonb;
  v_total integer;
  v_off integer := greatest(0, coalesce(p_offset, 0));
  v_lim integer := greatest(1, least(100, coalesce(p_limit, 50)));
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;
  select * into v_room from public.rooms where code = trim(p_code);
  if not found or (v_room.status <> 'done' and v_room.status <> 'waiting' and not public.is_room_participant(v_room.id)) then
    return jsonb_build_object('error', 'Not authorized.');
  end if;

  select count(*)::integer into v_total
  from public.squad_players sp
  where sp.room_id = v_room.id and sp.team_id = upper(trim(p_team_id));

  select coalesce(jsonb_agg(row_json), '[]'::jsonb) into v_items
  from (
    select jsonb_build_object(
      'id', p.id, 'name', p.name, 'role', p.role, 'overseas', p.overseas,
      'nationality', p.nationality, 'base', p.base_price, 'rating', p.rating,
      'confidence', p.confidence, 'price', sp.price, 'isRetained', sp.is_retained,
      'economy', case when p.stats is not null and (p.stats->>'economy') is not null then (p.stats->>'economy')::numeric else null end
    ) as row_json
    from public.squad_players sp
    join public.players p on p.id = sp.player_id
    where sp.room_id = v_room.id and sp.team_id = upper(trim(p_team_id))
    order by sp.is_retained desc, sp.sold_at desc, p.name asc
    offset v_off limit v_lim
  ) sub;

  return jsonb_build_object('error', null, 'teamId', upper(trim(p_team_id)), 'total', v_total, 'squad', v_items);
end;
$$;
