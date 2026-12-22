-- Auction Arena: Migration 0004 — Core Fixes, Shared Money Format, Identity, Lobby & Chat Schema
-- Safe to run on the existing live database (idempotent, never drops/renames in-use objects).
-- Run AFTER 0001, 0002, and 0003.

-- ============================================================================
-- 1. SHARED MONEY FORMATTER (mirrors src/lib/format.ts formatMoney())
--    All amounts stored in integer lakhs (₹L).
--    < 100 L -> "₹85 L" | >= 100 L -> "₹1 Cr", "₹1.25 Cr", "₹20.5 Cr", "₹120 Cr"
-- ============================================================================
create or replace function public.format_money(p_lakhs integer)
returns text language plpgsql immutable as $$
declare
  v_abs integer := abs(coalesce(p_lakhs, 0));
  v_sign text := case when coalesce(p_lakhs, 0) < 0 then '-' else '' end;
  v_cr text;
begin
  if v_abs < 100 then
    return v_sign || '₹' || v_abs::text || ' L';
  end if;
  v_cr := to_char(round((v_abs::numeric / 100.0), 2), 'FM999999990.00');
  v_cr := regexp_replace(v_cr, '\.00$', '');
  v_cr := regexp_replace(v_cr, '(\.\d)0$', '\1');
  return v_sign || '₹' || v_cr || ' Cr';
end;
$$;

-- ============================================================================
-- 2. TEXT NORMALIZATION, PROFANITY & DISPLAY NAME VALIDATION
-- ============================================================================
create or replace function public.normalize_text(p_raw text)
returns text language sql immutable as $$
  select trim(regexp_replace(regexp_replace(coalesce(p_raw, ''), E'[\\x00-\\x1F\\x7F]', '', 'g'), '\s+', ' ', 'g'));
$$;

create or replace function public.has_profanity(p_text text)
returns boolean language sql immutable as $$
  select lower(coalesce(p_text, '')) ~ '(\mfuck|\mshit|\mbitch|\masshole|\mbastard|\mdick\M|\mcunt|\mporn|\mnigg|\mslut|\mwhore|\mmadarchod|\mbhenchod|\mchutiya|\mgaand)';
$$;

create or replace function public.validate_display_name(p_name text)
returns text language plpgsql immutable as $$
declare
  v_clean text := public.normalize_text(p_name);
  v_low text := lower(v_clean);
begin
  if v_clean = '' then
    return 'Enter a display name to continue.';
  end if;
  if char_length(v_clean) < 2 or char_length(v_clean) > 20 then
    return 'Display name must be 2 to 20 characters.';
  end if;
  if v_clean !~ '^[A-Za-z0-9 .,''_-]+$' then
    return 'Use only letters, numbers, spaces, and basic punctuation (. , '' _ -).';
  end if;
  if v_low in ('host','the host','room host','system','admin','administrator','moderator','mod','auctioneer','auction arena','bot','official','support') then
    return 'That name is reserved. Choose a different display name.';
  end if;
  if v_low ~ '\msystem\M' or v_low ~ '^host\M' then
    return 'Names cannot impersonate the Host or System.';
  end if;
  if public.has_profanity(v_clean) then
    return 'Please choose a respectful display name.';
  end if;
  return null;
end;
$$;

-- ============================================================================
-- 3. PROFILES & RATE LIMITS TABLES
-- ============================================================================
create table if not exists public.profiles (
  user_id      uuid primary key references auth.users (id) on delete cascade,
  display_name text not null check (char_length(display_name) between 2 and 20),
  updated_at   timestamptz not null default now()
);

alter table public.profiles enable row level security;
drop policy if exists "profiles_select_authenticated" on public.profiles;
create policy "profiles_select_authenticated"
  on public.profiles for select to authenticated using (true);
-- Mutations happen exclusively via set_profile_name() SECURITY DEFINER RPC

create or replace function public.get_display_name(p_uid uuid)
returns text language sql stable security definer set search_path = public as $$
  select coalesce(
    (select display_name from public.profiles where user_id = p_uid),
    'Player'
  );
$$;

create table if not exists public.rate_limits (
  user_id      uuid not null references auth.users (id) on delete cascade,
  action       text not null,
  last_at      timestamptz not null default now(),
  window_start timestamptz not null default now(),
  window_count integer not null default 1,
  primary key (user_id, action)
);

alter table public.rate_limits enable row level security;
-- Zero client policies: accessible only inside SECURITY DEFINER functions

create or replace function public.check_rate_limit(
  p_uid uuid,
  p_action text,
  p_min_interval_ms integer,
  p_max_per_min integer default 60
) returns text language plpgsql security definer set search_path = public as $$
declare
  v_now timestamptz := now();
  v_row public.rate_limits%rowtype;
  v_elapsed_ms double precision;
begin
  select * into v_row from public.rate_limits
  where user_id = p_uid and action = p_action for update;

  if not found then
    insert into public.rate_limits (user_id, action, last_at, window_start, window_count)
    values (p_uid, p_action, v_now, v_now, 1);
    return null;
  end if;

  v_elapsed_ms := extract(epoch from (v_now - v_row.last_at)) * 1000.0;
  if p_min_interval_ms > 0 and v_elapsed_ms < p_min_interval_ms then
    return 'Too fast — please wait a moment before trying again.';
  end if;

  if extract(epoch from (v_now - v_row.window_start)) >= 60.0 then
    update public.rate_limits
    set last_at = v_now, window_start = v_now, window_count = 1
    where user_id = p_uid and action = p_action;
    return null;
  end if;

  if v_row.window_count >= p_max_per_min then
    return 'Rate limit reached — please slow down.';
  end if;

  update public.rate_limits
  set last_at = v_now, window_count = window_count + 1
  where user_id = p_uid and action = p_action;

  return null;
end;
$$;

-- ============================================================================
-- 4. ADDITIVE COLUMNS ON EXISTING TABLES
-- ============================================================================
alter table public.players add column if not exists age integer;
alter table public.players add column if not exists batting_style text;
alter table public.players add column if not exists bowling_style text;
alter table public.players add column if not exists source_url text;
alter table public.players add column if not exists source_date text;
alter table public.players add column if not exists unverified_fields text[];

alter table public.players drop constraint if exists players_pool_type_check;
alter table public.players add constraint players_pool_type_check
  check (pool_type in ('standard', 'replay_2027', 'mega', 'mega_real', 'ipl2027_retained'));

alter table public.rooms add column if not exists room_name text not null default 'Auction Room';
alter table public.rooms add column if not exists is_paused boolean not null default false;
alter table public.rooms add column if not exists paused_remaining_ms integer;
alter table public.rooms add column if not exists random_seed text;
alter table public.rooms add column if not exists player_sets jsonb not null default '[]'::jsonb;
alter table public.rooms add column if not exists opted_out_teams text[] not null default '{}';
alter table public.rooms add column if not exists rematch_from_code text;
alter table public.rooms add column if not exists rematch_code text;
alter table public.rooms add column if not exists bid_seq integer not null default 0;

alter table public.room_teams add column if not exists is_ready boolean not null default false;

alter table public.room_results add column if not exists is_claimed boolean not null default true;
alter table public.room_results add column if not exists under_min_squad boolean not null default false;
alter table public.room_results add column if not exists min_squad_warning text;

-- ============================================================================
-- 5. ROOM MEMBERS (players, spectators, kick enforcement)
-- ============================================================================
create table if not exists public.room_members (
  room_id       uuid not null references public.rooms (id) on delete cascade,
  user_id       uuid not null references auth.users (id) on delete cascade,
  role          text not null default 'player' check (role in ('player', 'spectator')),
  kicked        boolean not null default false,
  kicked_reason text,
  joined_at     timestamptz not null default now(),
  last_seen_at  timestamptz not null default now(),
  primary key (room_id, user_id)
);

create index if not exists idx_room_members_room on public.room_members (room_id, kicked, role);

alter table public.room_members enable row level security;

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

-- Keep legacy is_room_member compatible while respecting kicks and spectators
create or replace function public.is_room_member(p_room_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_room_participant(p_room_id);
$$;

drop policy if exists "room_members_select_participant" on public.room_members;
create policy "room_members_select_participant"
  on public.room_members for select to authenticated
  using (public.is_room_participant(room_id) or user_id = auth.uid());

-- Update private Realtime authorization: block kicked users, allow spectators & members
create or replace function public.can_access_room_topic(p_topic text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.rooms r
    where p_topic like 'room:%'
      and r.code = substring(p_topic from 6)
      and not public.is_kicked_from_room(r.id)
      and (
        r.host_id = auth.uid()
        or r.status = 'waiting'
        or public.is_room_participant(r.id)
      )
  );
$$;

-- ============================================================================
-- 6. ROOM CHAT MESSAGES (RLS: room members/spectators only, non-kicked)
-- ============================================================================
create table if not exists public.room_messages (
  id           bigserial primary key,
  room_id      uuid not null references public.rooms (id) on delete cascade,
  kind         text not null check (kind in ('user', 'system')),
  user_id      uuid references auth.users (id) on delete set null,
  sender_name  text not null,
  message_type text not null default 'chat',
  text         text not null check (char_length(text) between 1 and 200),
  meta         jsonb,
  created_at   timestamptz not null default now()
);

create index if not exists idx_room_messages_room_id on public.room_messages (room_id, id desc);

alter table public.room_messages enable row level security;

drop policy if exists "room_messages_select_member" on public.room_messages;
create policy "room_messages_select_member"
  on public.room_messages for select to authenticated
  using (public.is_room_participant(room_id));

drop policy if exists "room_messages_insert_member" on public.room_messages;
create policy "room_messages_insert_member"
  on public.room_messages for insert to authenticated
  with check (
    kind = 'user'
    and user_id = auth.uid()
    and public.is_room_participant(room_id)
    and char_length(trim(text)) between 1 and 200
  );

-- ============================================================================
-- 7. SAFE REALTIME BROADCAST & SYSTEM MESSAGE HELPERS
-- ============================================================================
create or replace function public.emit_room_event(
  p_code text,
  p_event text,
  p_payload jsonb default '{}'::jsonb
) returns void language plpgsql security definer set search_path = public, realtime as $$
begin
  if p_code is not null then
    perform realtime.send(
      coalesce(p_payload, '{}'::jsonb) || jsonb_build_object(
        'event', p_event,
        'code', p_code,
        'ts', extract(epoch from now()) * 1000
      ),
      p_event,
      'room:' || p_code,
      true
    );
  end if;
exception when others then
  -- Never roll back an auction transaction if broadcast fails in a stub/degraded environment
  null;
end;
$$;

create or replace function public.append_system_message(
  p_room_id uuid,
  p_room_code text,
  p_type text,
  p_text text,
  p_meta jsonb default null,
  p_collapse_lot integer default null
) returns public.room_messages language plpgsql security definer set search_path = public as $$
declare
  v_msg public.room_messages%rowtype;
  v_clean text := left(public.normalize_text(p_text), 200);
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

      perform public.emit_room_event(p_room_code, 'chat_message', jsonb_build_object(
        'replaced', true,
        'message', jsonb_build_object(
          'id', v_msg.id, 'kind', v_msg.kind, 'userId', null,
          'senderName', v_msg.sender_name, 'messageType', v_msg.message_type,
          'text', v_msg.text, 'meta', v_msg.meta, 'createdAt', v_msg.created_at
        )
      ));
      return v_msg;
    end if;
  end if;

  insert into public.room_messages (room_id, kind, user_id, sender_name, message_type, text, meta)
  values (p_room_id, 'system', null, 'System', p_type, v_clean, p_meta)
  returning * into v_msg;

  perform public.emit_room_event(p_room_code, 'chat_message', jsonb_build_object(
    'replaced', false,
    'message', jsonb_build_object(
      'id', v_msg.id, 'kind', v_msg.kind, 'userId', null,
      'senderName', v_msg.sender_name, 'messageType', v_msg.message_type,
      'text', v_msg.text, 'meta', v_msg.meta, 'createdAt', v_msg.created_at
    )
  ));
  return v_msg;
end;
$$;
