-- Auction Arena: Migration 0010 — Stop Logging Individual Bids in Lobby Chat
-- Chat now records SOLD / UNSOLD outcomes (plus room events), not every bid.
-- Safe on live DB (create or replace, never edits 0001-0009).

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
  v_res jsonb;
  v_valid_amount boolean;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code) for update;
  if not found then
    return jsonb_build_object('error', 'Room not found.');
  end if;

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
    'bidEntry', v_bid_entry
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
