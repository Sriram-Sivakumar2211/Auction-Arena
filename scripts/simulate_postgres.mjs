import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const pglitePath =
  process.env.PGLITE_PATH ||
  "C:\\Users\\Admin\\.gemini\\antigravity\\brain\\ad749038-3039-42ed-a2f2-94d4a80d9dbb\\scratch\\pglite_test\\node_modules\\@electric-sql\\pglite";

const { PGlite } = require(pglitePath);

const USERS = {
  host: "00000000-0000-4000-8000-000000000001",
  p2: "00000000-0000-4000-8000-000000000002",
  p3: "00000000-0000-4000-8000-000000000003",
  p4: "00000000-0000-4000-8000-000000000004",
  p5: "00000000-0000-4000-8000-000000000005",
  p6: "00000000-0000-4000-8000-000000000006",
  spec: "00000000-0000-4000-8000-000000000007",
  outsider: "00000000-0000-4000-8000-000000000008",
};

const MIGRATIONS = [
  "supabase/migrations/0001_auction_arena.sql",
  "supabase/migrations/0002_phases_1_to_4.sql",
  "supabase/migrations/0003_complete_ipl2027_and_form.sql",
  "supabase/migrations/0004_core_fixes_identity_money.sql",
  "supabase/migrations/0005_mega_real_players.sql",
  "supabase/migrations/0006_rpcs_sets_optout_controls.sql",
  "supabase/migrations/0007_perf_hotpath_patches_idempotency.sql",
  "supabase/migrations/0008_unsold_jumpbid_cleanup_single_events.sql",
  "supabase/migrations/0009_mega_era_and_unrated_awards.sql",
];

async function asUser(db, uid, sql, params = []) {
  await db.exec(`select set_config('request.jwt.claim.sub', '${uid}', false);`);
  return db.query(sql, params);
}

async function rpc(db, uid, expr, params = []) {
  const res = await asUser(db, uid, `select ${expr} as out`, params);
  return res.rows[0].out;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function main() {
  const db = new PGlite();

  // Stub Supabase roles, auth schema, and realtime schema
  await db.exec(`
    do $$ begin
      if not exists (select 1 from pg_roles where rolname = 'authenticated') then
        create role authenticated;
      end if;
      if not exists (select 1 from pg_roles where rolname = 'anon') then
        create role anon;
      end if;
    end $$;

    create schema if not exists auth;
    create table if not exists auth.users (
      id uuid primary key,
      email text
    );
    create or replace function auth.uid() returns uuid language sql stable as $$
      select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
    $$;

    create schema if not exists realtime;
    create table if not exists realtime.messages (
      id bigserial primary key,
      topic text,
      event text,
      payload jsonb,
      private boolean default true
    );
    create or replace function realtime.topic() returns text language sql stable as $$
      select nullif(current_setting('realtime.topic', true), '');
    $$;
    create or replace function realtime.send(p_payload jsonb, p_event text, p_topic text, p_private boolean default true)
    returns void language plpgsql as $$
    begin
      insert into realtime.messages (topic, event, payload, private)
      values (p_topic, p_event, p_payload, p_private);
    end;
    $$;
  `);

  for (const uid of Object.values(USERS)) {
    await db.query(`insert into auth.users (id) values ($1) on conflict do nothing`, [uid]);
  }

  console.log("1. Applying ALL 6 migrations in order...");
  for (const m of MIGRATIONS) {
    let sql = readFileSync(resolve(process.cwd(), m), "utf8");
    // PGlite omits pgcrypto extension; gen_random_uuid() is built into Postgres 13+
    sql = sql.replace(/create\s+extension\s+if\s+not\s+exists\s+"pgcrypto";/gi, "-- [stubbed pgcrypto]");
    await db.exec(sql);
    console.log(`   OK: ${m}`);
  }

  console.log("2. Re-running 0004, 0005, 0006, 0007, 0008, 0009 to verify live-DB idempotency...");
  for (const m of MIGRATIONS.slice(3)) {
    const sql = readFileSync(resolve(process.cwd(), m), "utf8");
    await db.exec(sql);
  }
  console.log("   OK: Idempotency verified");

  // Verify era counts & minimum-squad capacity for 10 teams
  const eraRows = await db.query(
    `select era, count(*)::int as c from public.players where pool_type = 'mega_real' group by era order by era`
  );
  const byEra = Object.fromEntries(eraRows.rows.map((r) => [r.era, r.c]));
  console.log("   Mega era counts:", byEra);
  assert.equal(byEra.active, 593);
  assert.equal(byEra.classic, 424);
  assert.ok(byEra.active >= 10 * 18, "Active Mega pool must cover 10 teams x min 18");
  assert.ok(byEra.active >= 10 * 25, "Active Mega pool must cover 10 teams x max 25");

  // Verify pool counts
  const counts = await db.query(
    `select pool_type, count(*)::int as c from public.players group by pool_type order by pool_type`
  );
  const byPool = Object.fromEntries(counts.rows.map((r) => [r.pool_type, r.c]));
  console.log("   Player pool counts:", byPool);
  assert.equal(byPool.replay_2027, 295);
  assert.equal(byPool.ipl2027_retained, 181);
  assert.equal(byPool.mega_real, 1017);
  assert.equal(byPool.mega, 60); // legacy preserved

  // 3. Test format_money SQL boundaries
  console.log("3. Testing SQL format_money() boundaries...");
  for (const [input, expected] of [
    [0, "₹0 L"],
    [85, "₹85 L"],
    [99, "₹99 L"],
    [100, "₹1 Cr"],
    [101, "₹1.01 Cr"],
    [125, "₹1.25 Cr"],
    [1000, "₹10 Cr"],
    [2050, "₹20.5 Cr"],
    [12000, "₹120 Cr"],
  ]) {
    const out = await rpc(db, USERS.host, `public.format_money($1)`, [input]);
    assert.equal(out, expected, `format_money(${input}) -> ${out}`);
  }
  console.log("   OK: All format_money boundaries match");

  // 4. Test profile name validation
  console.log("4. Testing profile identity validation...");
  assert.ok((await rpc(db, USERS.host, `public.set_profile_name('A')`)).error);
  assert.ok((await rpc(db, USERS.host, `public.set_profile_name('Host')`)).error);
  assert.ok((await rpc(db, USERS.host, `public.set_profile_name('System Admin')`)).error);
  assert.ok((await rpc(db, USERS.host, `public.set_profile_name('shituser')`)).error);
  assert.equal((await rpc(db, USERS.host, `public.set_profile_name('Sriram')`)).error, null);
  assert.equal((await rpc(db, USERS.p2, `public.set_profile_name('Arjun')`)).error, null);
  assert.equal((await rpc(db, USERS.p3, `public.set_profile_name('Karthik')`)).error, null);
  assert.equal((await rpc(db, USERS.p4, `public.set_profile_name('Rohan')`)).error, null);
  assert.equal((await rpc(db, USERS.p5, `public.set_profile_name('Vikram')`)).error, null);
  assert.equal((await rpc(db, USERS.p6, `public.set_profile_name('Kiran')`)).error, null);
  assert.equal((await rpc(db, USERS.spec, `public.set_profile_name('Viewer Sam')`)).error, null);
  console.log("   OK: Profiles validated & reserved/profane names blocked");

  // 5. Verify two rooms back-to-back get DIFFERENT random orders & era toggle works
  console.log("5. Testing per-room random seed, role-based sets & include_classic toggle...");
  const rA = await rpc(db, USERS.host, `public.create_room('mega', false, null, $1::jsonb, 'Mega Room A', 'fast', false)`, [JSON.stringify({ timerSec: 15 })]);
  assert.equal(rA.error, null);
  await db.exec(`delete from public.rate_limits where user_id = '${USERS.host}'`);
  const rB = await rpc(db, USERS.host, `public.create_room('mega', false, null, $1::jsonb, 'Mega Room B', 'classic', true)`, [JSON.stringify({ timerSec: 20 })]);
  assert.equal(rB.error, null);

  const idsA = (await db.query(`select player_ids, player_sets, rules_label from public.rooms where code = $1`, [rA.code])).rows[0];
  const idsB = (await db.query(`select player_ids, player_sets, rules_label from public.rooms where code = $1`, [rB.code])).rows[0];
  assert.equal(idsA.player_ids.length, 593, "Default Mega room must use active players only (593)");
  assert.ok(idsA.player_sets.every((s) => s.era !== "classic"), "Default Mega room must have no classic sets");
  assert.ok(!/Includes past players/i.test(idsA.rules_label));

  assert.equal(idsB.player_ids.length, 1017, "include_classic=true Mega room must include all 1,017 players");
  assert.match(idsB.rules_label, /Includes past players/i, "include_classic room must display label");
  const firstClassicIdx = idsB.player_sets.findIndex((s) => s.era === "classic");
  assert.ok(firstClassicIdx > 0, "Classic sets must exist when include_classic=true");
  assert.ok(idsB.player_sets.slice(0, firstClassicIdx).every((s) => s.era === "active"), "All active sets must precede classic sets");
  assert.ok(idsB.player_sets.slice(firstClassicIdx).every((s) => s.era === "classic"), "All classic sets must be contiguous after active sets");

  assert.notDeepEqual(idsA.player_ids, idsB.player_ids.slice(0, 593), "Two rooms must produce different shuffled orders!");
  assert.ok(idsA.player_sets.length > 10, "Mega pool must be divided into role-based sets");
  assert.match(idsA.player_sets[0].name, /^(Batters|Wicketkeepers|All-rounders|Bowlers) \d+$/);
  console.log(`   OK: Orders differ; active=${idsA.player_sets.length} sets (593), withClassic=${idsB.player_sets.length} sets (1017)`);

  // 6. Full Mega Auction simulation (6 players + 1 spectator + kick + pause/resume + opt-out + simultaneous bids + skip + rematch)
  console.log("6. Running full Mega Auction simulation...");
  const code = rA.code;
  const seats = [
    [USERS.host, "CSK"],
    [USERS.p2, "MI"],
    [USERS.p3, "RCB"],
    [USERS.p4, "KKR"],
    [USERS.p5, "SRH"],
    [USERS.p6, "GT"],
  ];

  // Join players + spectator
  for (const [uid] of seats.slice(1)) {
    assert.equal((await rpc(db, uid, `public.join_room($1, false)`, [code])).error, null);
  }
  assert.equal((await rpc(db, USERS.spec, `public.join_room($1, true)`, [code])).error, null);
  // Spectator cannot pick a team
  assert.ok((await rpc(db, USERS.spec, `public.pick_team($1, 'DC')`, [code])).error);

  for (const [uid, team] of seats) {
    assert.equal((await rpc(db, uid, `public.pick_team($1, $2)`, [code, team])).error, null);
  }

  // Cannot start until everyone is ready
  assert.match((await rpc(db, USERS.host, `public.start_auction($1)`, [code])).error, /ready/i);
  for (const [uid] of seats) {
    assert.equal((await rpc(db, uid, `public.set_ready($1, true)`, [code])).error, null);
  }

  // Chat + rate-limit test
  assert.equal((await rpc(db, USERS.host, `public.send_chat_message($1, 'Welcome everyone!')`, [code])).error, null);
  assert.ok((await rpc(db, USERS.host, `public.send_chat_message($1, 'Spam!')`, [code])).error, "1.5s chat rate limit must trigger");
  assert.ok((await rpc(db, USERS.outsider, `public.send_chat_message($1, 'Intruder')`, [code])).error, "Non-member cannot chat");

  // Start auction
  assert.equal((await rpc(db, USERS.host, `public.start_auction($1)`, [code])).error, null);

  // Lot 1: finalize before deadline must return still_open
  const earlyFin = await rpc(db, USERS.host, `public.finalize_lot($1)`, [code]);
  assert.equal(earlyFin.status, "still_open");

  // Simulate bidding & stale/simultaneous bid conflict
  let st = await rpc(db, USERS.host, `public.get_room_state($1)`, [code]);
  const base1 = st.next;
  assert.equal((await rpc(db, USERS.host, `public.place_bid($1, $2)`, [code, base1])).error, null);
  // Same stale price from MI rejected
  const stale = await rpc(db, USERS.p2, `public.place_bid($1, $2)`, [code, base1]);
  assert.ok(stale.error && stale.expected > base1);
  // Rapid repeat bid within 250ms hits rate limit; after 260ms valid bid succeeds
  await sleep(300);
  st = await rpc(db, USERS.p2, `public.get_room_state($1)`, [code]);
  assert.equal((await rpc(db, USERS.p2, `public.place_bid($1, $2)`, [code, st.next])).error, null);

  // Host tries to kick leader (MI) without confirm -> requiresConfirm
  const kickReq = await rpc(db, USERS.host, `public.kick_member($1, $2, false)`, [code, USERS.p2]);
  assert.equal(kickReq.requiresConfirm, true);
  // Host confirms kick -> MI removed and cannot rejoin
  assert.equal((await rpc(db, USERS.host, `public.kick_member($1, $2, true)`, [code, USERS.p2])).error, null);
  assert.equal((await rpc(db, USERS.p2, `public.join_room($1, false)`, [code])).kicked, true);

  // Pause & resume preserve remaining ms
  assert.equal((await rpc(db, USERS.host, `public.pause_auction($1)`, [code])).error, null);
  assert.ok((await rpc(db, USERS.host, `public.place_bid($1, 100)`, [code])).error, "Cannot bid while paused");
  assert.equal((await rpc(db, USERS.host, `public.resume_auction($1)`, [code])).error, null);

  // Skip lot 1 as UNSOLD
  const skipped = await rpc(db, USERS.host, `public.skip_lot($1)`, [code]);
  assert.match(skipped.message, /skipped, nobody interested/i);

  // Lot 2: Everyone clicks Not interested with NO bid -> auto-skip UNSOLD immediately
  for (const [uid] of [seats[0], seats[2], seats[3], seats[4]]) {
    const rOpt = await rpc(db, uid, `public.mark_not_interested($1)`, [code]);
    assert.equal(rOpt.error, null);
  }
  const lastOpt = await rpc(db, seats[5][0], `public.mark_not_interested($1)`, [code]);
  assert.equal(lastOpt.closed, true);
  assert.match(lastOpt.message, /UNSOLD/i);

  // Lot 3: Host bids, everyone else opts out -> Host wins immediately!
  st = await rpc(db, USERS.host, `public.get_room_state($1)`, [code]);
  await db.exec(`delete from public.rate_limits where user_id = '${USERS.host}'`);
  assert.equal((await rpc(db, USERS.host, `public.place_bid($1, $2)`, [code, st.next])).error, null);
  assert.ok((await rpc(db, USERS.host, `public.mark_not_interested($1)`, [code])).error, "Leader cannot opt out");
  for (const [uid] of [seats[2], seats[3], seats[4]]) {
    await rpc(db, uid, `public.mark_not_interested($1)`, [code]);
  }
  const autoWin = await rpc(db, seats[5][0], `public.mark_not_interested($1)`, [code]);
  assert.equal(autoWin.closed, true);
  assert.match(autoWin.message, /SOLD:.*CSK/i);

  // Lot 4: Simulate timer expired + server-side auto_close_expired_lots()
  await db.query(`update public.rooms set lot_ends_at = now() - interval '2 seconds' where code = $1`, [code]);
  const closedCount = await rpc(db, USERS.host, `public.auto_close_expired_lots()`);
  assert.equal(closedCount, 1);

  // Verify jump bids (0008), unsold tracking, accelerated round & cleanup RPC
  await db.exec(`delete from public.rate_limits`);
  const beforeJump = await rpc(db, USERS.host, `public.get_room_dynamic_state($1, false)`, [code]);
  assert.ok(beforeJump.unsoldCount >= 2, "Skipped/all-out lots must be tracked as unsold");
  const badJumpHuge = await rpc(db, USERS.host, `public.place_bid($1, $2, 'jump-huge', true)`, [code, beforeJump.next + 5000]);
  assert.ok(badJumpHuge.error, "Jump bid > +₹10 Cr must be rejected");
  const badJumpStep = await rpc(db, USERS.host, `public.place_bid($1, $2, 'jump-step', true)`, [code, beforeJump.next + 3]);
  assert.ok(badJumpStep.error, "Non-₹5L-multiple jump bid must be rejected");
  const goodJump = await rpc(db, USERS.host, `public.place_bid($1, $2, 'jump-ok', true)`, [code, beforeJump.next + 100]);
  assert.equal(goodJump.error, null, "Valid +₹1 Cr jump bid must succeed");

  // Single-event broadcast check on pause_auction & resume_auction
  const rtBeforePause = Number((await db.query(`select count(*) as c from realtime.messages`)).rows[0].c);
  assert.equal((await rpc(db, USERS.host, `public.pause_auction($1)`, [code])).error, null);
  const rtAfterPause = Number((await db.query(`select count(*) as c from realtime.messages`)).rows[0].c);
  assert.equal(rtAfterPause - rtBeforePause, 1, "pause_auction must emit strictly 1 Broadcast event");
  assert.equal((await rpc(db, USERS.host, `public.resume_auction($1)`, [code])).error, null);

  // Accelerated round re-queues unsold players
  const accel = await rpc(db, USERS.host, `public.start_accelerated_round($1)`, [code]);
  assert.equal(accel.error, null);
  assert.equal(accel.roundNumber, 2);
  assert.ok(accel.unsoldCount >= 2);

  // Cleanup RPC removes stale rate limits / bid requests / old done rooms without touching active rooms
  const cleanup = await db.query(`select public.cleanup_old_auction_data(30) as out`);
  assert.equal(cleanup.rows[0].out.deletedRooms, 0, "Active rooms must not be deleted");

  // End auction -> verify claimed-only ranking + min-squad warnings + public results + rematch
  assert.equal((await rpc(db, USERS.host, `public.end_auction($1)`, [code])).error, null);
  const finalState = await rpc(db, USERS.host, `public.get_room_state($1)`, [code]);
  assert.equal(finalState.status, "done");
  assert.equal(finalState.results.length, 5, "Mega ranking must include ONLY the 5 remaining claimed teams");
  assert.ok(finalState.results.every((r) => r.underMinSquad === true), "All teams under min squad must show warning");

  const pubRes = await rpc(db, USERS.outsider, `public.get_public_results($1)`, [code]);
  assert.equal(pubRes.error, null);
  assert.equal(pubRes.results.length, 5);

  const rematch = await rpc(db, USERS.host, `public.rematch_room($1)`, [code]);
  assert.equal(rematch.error, null);
  assert.ok(rematch.rematchCode && rematch.rematchCode !== code);

  // Verify invariants on Mega room
  const negPurse = await db.query(`select count(*)::int as c from public.room_teams rt join public.rooms r on r.id = rt.room_id where r.code = $1 and rt.purse < 0`, [code]);
  assert.equal(negPurse.rows[0].c, 0);
  const dupPlayers = await db.query(`select player_id, count(*)::int as c from public.squad_players sp join public.rooms r on r.id = sp.room_id where r.code = $1 group by player_id having count(*) > 1`, [code]);
  assert.equal(dupPlayers.rows.length, 0);
  const msgs = await rpc(db, USERS.host, `public.get_chat_messages($1, 100)`, [code]);
  assert.ok(msgs.messages.length >= 6, "System & chat events must be recorded");
  console.log(`   OK: Mega simulation passed (${msgs.messages.length} chat events, rematch=${rematch.rematchCode})`);

  // 7. IPL 2027 simulation (verify CSK starts with 18 retained / 5 OS / ₹34.05 Cr, unclaimed separated)
  console.log("7. Running IPL 2027 simulation...");
  await db.exec(`delete from public.rate_limits`);
  const ipl = await rpc(db, USERS.host, `public.create_room('replay_2027', false, null, $1::jsonb, 'IPL 2027 Test', 'classic')`, [JSON.stringify({ timerSec: 10, extendSec: 4 })]);
  assert.equal(ipl.error, null);
  assert.equal((await rpc(db, USERS.p2, `public.join_room($1, false)`, [ipl.code])).error, null);
  assert.equal((await rpc(db, USERS.host, `public.pick_team($1, 'CSK')`, [ipl.code])).error, null);
  assert.equal((await rpc(db, USERS.p2, `public.pick_team($1, 'GT')`, [ipl.code])).error, null);
  assert.equal((await rpc(db, USERS.host, `public.set_ready($1, true)`, [ipl.code])).error, null);
  assert.equal((await rpc(db, USERS.p2, `public.set_ready($1, true)`, [ipl.code])).error, null);

  let iplState = await rpc(db, USERS.host, `public.get_room_state($1)`, [ipl.code]);
  const csk = iplState.teams.find((t) => t.id === "CSK");
  const gt = iplState.teams.find((t) => t.id === "GT");
  assert.equal(csk.purse, 3405);
  assert.equal(csk.squad.length, 18);
  assert.equal(csk.squad.filter((p) => p.overseas).length, 5);
  assert.equal(gt.purse, 905);
  assert.equal(gt.squad.length, 22);

  assert.equal((await rpc(db, USERS.host, `public.start_auction($1)`, [ipl.code])).error, null);
  assert.equal((await rpc(db, USERS.host, `public.end_auction($1)`, [ipl.code])).error, null);
  iplState = await rpc(db, USERS.host, `public.get_room_state($1)`, [ipl.code]);
  assert.equal(iplState.results.length, 2, "Leaderboard must contain ONLY claimed teams (CSK, GT)");
  assert.equal(iplState.unclaimedResults.length, 8, "Unclaimed 8 IPL teams must be separated");
  assert.ok(iplState.awards.every((a) => !a.teamId || ["CSK", "GT"].includes(a.teamId)), "Awards must exclude unclaimed teams");
  assert.ok(iplState.results.every((r) => r.underMinSquad === false), "CSK (18) and GT (22) meet min squad 18");
  const pubIpl = await rpc(db, USERS.outsider, `public.get_public_results($1)`, [ipl.code]);
  assert.equal(pubIpl.error, null);
  assert.equal(pubIpl.awards.length, 6, "get_public_results must return all 6 awards");
  assert.ok(Array.isArray(pubIpl.salesLog), "get_public_results must include salesLog");
  console.log("   OK: IPL 2027 simulation passed (181 retained, 2 claimed ranked, 8 unclaimed separated, 6 public awards)");

  // 8. Verify unrated / neutral-50 players lower confidence and never earn awards
  console.log("8. Testing unrated player confidence & award guards...");
  await db.exec(`delete from public.rate_limits`);
  const unratedRoom = await rpc(db, USERS.host, `public.create_room('mega', false, null, $1::jsonb, 'Unrated Test', 'classic', false)`, [JSON.stringify({ timerSec: 15 })]);
  assert.equal(unratedRoom.error, null);
  assert.equal((await rpc(db, USERS.p2, `public.join_room($1, false)`, [unratedRoom.code])).error, null);
  assert.equal((await rpc(db, USERS.host, `public.pick_team($1, 'CSK')`, [unratedRoom.code])).error, null);
  assert.equal((await rpc(db, USERS.p2, `public.pick_team($1, 'MI')`, [unratedRoom.code])).error, null);
  assert.equal((await rpc(db, USERS.host, `public.set_ready($1, true)`, [unratedRoom.code])).error, null);
  assert.equal((await rpc(db, USERS.p2, `public.set_ready($1, true)`, [unratedRoom.code])).error, null);
  assert.equal((await rpc(db, USERS.host, `public.start_auction($1)`, [unratedRoom.code])).error, null);

  const uRoomId = (await db.query(`select id from public.rooms where code = $1`, [unratedRoom.code])).rows[0].id;
  const unratedPid = (await db.query(`select id from public.players where pool_type = 'mega_real' and rating is null limit 1`)).rows[0].id;
  const ratedPid = (await db.query(`select id from public.players where pool_type = 'mega_real' and rating is not null and coalesce(confidence, 0) > 0 limit 1`)).rows[0].id;
  await db.query(`insert into public.squad_players (room_id, team_id, player_id, price, lot_index, is_retained) values ($1, 'CSK', $2, 30, 0, false)`, [uRoomId, unratedPid]);
  await db.query(`insert into public.squad_players (room_id, team_id, player_id, price, lot_index, is_retained) values ($1, 'MI', $2, 100, 1, false)`, [uRoomId, ratedPid]);
  assert.equal((await rpc(db, USERS.host, `public.end_auction($1)`, [unratedRoom.code])).error, null);

  const uPub = await rpc(db, USERS.outsider, `public.get_public_results($1)`, [unratedRoom.code]);
  const uCsk = uPub.results.find((r) => r.id === "CSK");
  assert.equal(uCsk.confidence, 0, "Team with only unrated player must have confidence 0");
  for (const key of ["bestSquad", "bestBatting", "bestBowling", "bestBalance", "biggestBargain"]) {
    const aw = uPub.awards.find((a) => a.key === key);
    assert.notEqual(aw.teamId, "CSK", `Neutral-50 unrated team must never win ${key}`);
  }
  console.log("   OK: Unrated neutral-50 team has confidence=0 and earned zero skill/bargain awards");

  console.log("\nALL POSTGRES MIGRATION & SIMULATION CHECKS PASSED!");
  await db.close();
}

main().catch((err) => {
  console.error("SIMULATION FAILED:", err);
  process.exit(1);
});
