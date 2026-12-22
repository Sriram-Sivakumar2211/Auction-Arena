import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { createRequire } from "node:module";
import { performance } from "node:perf_hooks";

const require = createRequire(import.meta.url);
const pglitePath =
  process.env.PGLITE_PATH ||
  "C:\\Users\\Admin\\.gemini\\antigravity\\brain\\ad749038-3039-42ed-a2f2-94d4a80d9dbb\\scratch\\pglite_test\\node_modules\\@electric-sql\\pglite";

const { PGlite } = require(pglitePath);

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

function pct(sorted, p) {
  if (!sorted.length) return 0;
  const idx = Math.min(sorted.length - 1, Math.max(0, Math.ceil((p / 100) * sorted.length) - 1));
  return Number(sorted[idx].toFixed(2));
}

function stats(arr) {
  const s = [...arr].sort((a, b) => a - b);
  return {
    n: s.length,
    p50: pct(s, 50),
    p95: pct(s, 95),
    max: Number((s[s.length - 1] ?? 0).toFixed(2)),
    mean: Number((s.reduce((a, b) => a + b, 0) / Math.max(1, s.length)).toFixed(2)),
  };
}

async function rpc(db, uid, expr, params = []) {
  const t0 = performance.now();
  const out = await db.transaction(async (tx) => {
    await tx.query(`select set_config('request.jwt.claim.sub', $1, true)`, [uid]);
    const res = await tx.query(`select ${expr} as out`, params);
    return res.rows[0].out;
  });
  const ms = performance.now() - t0;
  return { out, ms, bytes: Buffer.byteLength(JSON.stringify(out ?? null), "utf8") };
}

async function setupDb() {
  const db = new PGlite();
  await db.exec(`
    do $$ begin
      if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
      if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
    end $$;
    create schema if not exists auth;
    create table if not exists auth.users (id uuid primary key, email text);
    create or replace function auth.uid() returns uuid language sql stable as $$
      select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
    $$;
    create schema if not exists realtime;
    create table if not exists realtime.messages (
      id bigserial primary key, topic text, event text, payload jsonb, private boolean default true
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

  for (const m of MIGRATIONS) {
    let sql = readFileSync(resolve(process.cwd(), m), "utf8");
    sql = sql.replace(/create\s+extension\s+if\s+not\s+exists\s+"pgcrypto";/gi, "-- stubbed");
    await db.exec(sql);
  }
  // Verify idempotent re-run of 0007, 0008 & 0009
  await db.exec(readFileSync(resolve(process.cwd(), MIGRATIONS[6]), "utf8"));
  await db.exec(readFileSync(resolve(process.cwd(), MIGRATIONS[7]), "utf8"));
  await db.exec(readFileSync(resolve(process.cwd(), MIGRATIONS[8]), "utf8"));
  return db;
}

async function main() {
  const db = await setupDb();
  const TEAMS = ["CSK", "DC", "GT", "KKR", "LSG", "MI", "PBKS", "RCB", "RR", "SRH"];
  const users = [];
  for (let i = 1; i <= 50; i++) {
    const uid = `00000000-0000-4000-9000-${String(i).padStart(12, "0")}`;
    users.push(uid);
    await db.query(`insert into auth.users (id) values ($1) on conflict do nothing`, [uid]);
    await rpc(db, uid, `public.set_profile_name($1)`, [`Bidder${i}`]);
  }

  // 1. After SQL micro-benchmarks + EXPLAIN in IPL 2027 room
  const created = await rpc(
    db,
    users[0],
    `public.create_room('replay_2027', false, 'Bidder1', $1::jsonb, 'After IPL', 'classic')`,
    [JSON.stringify({ timerSec: 15, extendSec: 5 })]
  );
  const code = created.out.code;

  for (let i = 0; i < 10; i++) {
    if (i > 0) await rpc(db, users[i], `public.join_room($1, false)`, [code]);
    await rpc(db, users[i], `public.pick_team($1, $2)`, [code, TEAMS[i]]);
    await rpc(db, users[i], `public.set_ready($1, true)`, [code]);
  }
  await rpc(db, users[0], `public.start_auction($1)`, [code]);
  await db.exec(`delete from public.rate_limits`);

  const staticRes = await rpc(db, users[0], `public.get_room_static_state($1)`, [code]);
  const dynLat = [];
  const dynBytes = [];
  for (let i = 0; i < 20; i++) {
    const d = await rpc(db, users[i % 10], `public.get_room_dynamic_state($1, false)`, [code]);
    dynLat.push(d.ms);
    dynBytes.push(d.bytes);
  }
  const squadLazy = await rpc(db, users[0], `public.get_team_squad($1, 'CSK', 0, 50)`, [code]);

  const bidLat = [];
  const bidBytes = [];
  const bidEvents = [];
  let state = (await rpc(db, users[0], `public.get_room_dynamic_state($1, false)`, [code])).out;

  // Test idempotency key + 30 bids
  for (let i = 0; i < 30; i++) {
    const bidderIdx = i % 10;
    if (TEAMS[bidderIdx] === state.leader) continue;
    await db.exec(`delete from public.rate_limits where user_id = '${users[bidderIdx]}'`);
    const reqId = `req-bench-${i}`;
    const beforeEvt = Number((await db.query(`select count(*) as c from realtime.messages`)).rows[0].c);
    const b = await rpc(db, users[bidderIdx], `public.place_bid($1, $2, $3)`, [code, state.next, reqId]);
    const afterEvt = Number((await db.query(`select count(*) as c from realtime.messages`)).rows[0].c);
    assert.equal(b.out.error, null);
    assert.ok(b.out.next > b.out.bid, "place_bid must return next bid");
    // Retry exact same idempotency key -> must return deduplicated cached response!
    const dup = await rpc(db, users[bidderIdx], `public.place_bid($1, $2, $3)`, [code, state.next, reqId]);
    assert.equal(dup.out.deduplicated, true);
    assert.equal(dup.out.bid, b.out.bid);

    bidLat.push(b.ms);
    bidBytes.push(b.bytes);
    bidEvents.push(afterEvt - beforeEvt);
    state = { ...state, ...b.out };
  }

  // Test EXPLAIN on optimized room_teams composite index
  const roomRow = (await db.query(`select * from public.rooms where code = $1`, [code])).rows[0];
  await db.exec(`select set_config('request.jwt.claim.sub', '${users[0]}', false);`);
  const ex = await db.query(
    `EXPLAIN (ANALYZE, BUFFERS) select * from public.room_teams where room_id = $1 and owner_id = $2`,
    [roomRow.id, users[0]]
  );
  console.log("\n--- AFTER EXPLAIN: room_teams lookup by room_id + owner_id ---");
  for (const r of ex.rows) console.log(r["QUERY PLAN"]);

  // Measure finalize_lot AFTER
  const finLat = [];
  const finBytes = [];
  const finEvents = [];
  for (let i = 0; i < 10; i++) {
    await db.query(`update public.rooms set lot_ends_at = now() - interval '1 second' where code = $1`, [code]);
    const beforeEvt = Number((await db.query(`select count(*) as c from realtime.messages`)).rows[0].c);
    const f = await rpc(db, users[0], `public.finalize_lot($1)`, [code]);
    const afterEvt = Number((await db.query(`select count(*) as c from realtime.messages`)).rows[0].c);
    finLat.push(f.ms);
    finBytes.push(f.bytes);
    finEvents.push(afterEvt - beforeEvt);
  }

  // Verify patch-vs-refetch consistency across lot_patch & lot_closed Broadcast payloads!
  const beforeSeqRes = await rpc(db, users[0], `public.get_room_dynamic_state($1, false)`, [code]);
  const baseDyn = beforeSeqRes.out;
  const rtRows = (await db.query(
    `select event, payload from realtime.messages where topic = $1 order by id asc`,
    [`room:${code}`]
  )).rows;
  let patched = structuredClone(baseDyn);
  for (const row of rtRows) {
    const p = row.payload;
    if (p.bidSeq && p.bidSeq <= (patched.bidSeq ?? 0)) continue;
    if (row.event === "lot_patch") {
      patched = {
        ...patched,
        bid: p.bid,
        leader: p.leader,
        next: p.next,
        bidSeq: p.bidSeq,
        lotEndsAt: p.lotEndsAt,
      };
    } else if (row.event === "lot_closed") {
      patched = {
        ...patched,
        status: p.status,
        lot: p.lot,
        last: p.last,
        bid: p.bid ?? 0,
        leader: p.leader ?? null,
        next: p.next ?? 0,
        bidSeq: p.bidSeq,
        lotEndsAt: p.lotEndsAt ?? null,
      };
    }
  }
  const refetched = (await rpc(db, users[0], `public.get_room_dynamic_state($1, false)`, [code])).out;
  assert.equal(patched.bidSeq, refetched.bidSeq, "Patch bidSeq must match fresh refetch");
  assert.equal(patched.lot, refetched.lot, "Patch lot must match fresh refetch");
  assert.equal(patched.bid, refetched.bid, "Patch bid must match fresh refetch");
  assert.equal(patched.leader, refetched.leader, "Patch leader must match fresh refetch");
  assert.equal(patched.next, refetched.next, "Patch next must match fresh refetch");
  assert.equal(patched.last, refetched.last, "Patch last must match fresh refetch");
  console.log("   OK: Patch-vs-refetch consistency verified at bidSeq=" + refetched.bidSeq);

  // =========================================================================
  // 2. CONCURRENCY STORM LOAD TEST: 10 & 50 SIMULTANEOUS BIDDERS x 100 LOTS!
  // =========================================================================
  console.log("\nRunning concurrency storm load tests (100 lots, 10 & 50 concurrent bidders)...");
  await db.exec(`delete from public.rate_limits`);
  const stormRoom = await rpc(
    db,
    users[0],
    `public.create_room('mega', false, 'Bidder1', $1::jsonb, 'Storm Mega 100', 'big_purse')`,
    [JSON.stringify({ purse: 20000, minSquad: 1, maxSquad: 35, maxOverseas: 35, timerSec: 20 })]
  );
  assert.equal(stormRoom.out.error, null);
  const sCode = stormRoom.out.code;

  for (let i = 0; i < 10; i++) {
    if (i > 0) await rpc(db, users[i], `public.join_room($1, false)`, [sCode]);
    await rpc(db, users[i], `public.pick_team($1, $2)`, [sCode, TEAMS[i]]);
    await rpc(db, users[i], `public.set_ready($1, true)`, [sCode]);
  }
  await rpc(db, users[0], `public.start_auction($1)`, [sCode]);
  await db.exec(`delete from public.rate_limits`);

  // Helper to run 100 lots with configurable storm concurrency (50 lots @ 10 concurrent, 50 lots @ 50 scripted callers sharing/contending!)
  const storm10Lat = [];
  const storm50Lat = [];
  let winnersCount = 0;

  for (let lot = 0; lot < 100; lot++) {
    const cur = (await rpc(db, users[0], `public.get_room_dynamic_state($1, false)`, [sCode])).out;
    if (cur.status !== "live") break;
    assert.equal(cur.lot, lot);

    const stormSize = lot < 50 ? 10 : 50;
    const waveArr = stormSize === 10 ? storm10Lat : storm50Lat;

    // 3 competitive waves per lot: everyone clicks the exact same expected price simultaneously!
    let expectedPrice = cur.next;
    let highestCommitted = 0;
    let currentLeader = null;

    for (let wave = 0; wave < 3; wave++) {
      await db.exec(`delete from public.rate_limits`);
      const promises = [];
      for (let b = 0; b < stormSize; b++) {
        // Users 0..9 own teams 0..9; users 10..49 also storm place_bid (testing seated contention + unseated fast rejection simultaneously)
        const uid = users[b % 50];
        const reqId = `storm-${lot}-${wave}-${b}`;
        promises.push(rpc(db, uid, `public.place_bid($1, $2, $3)`, [sCode, expectedPrice, reqId]));
      }
      const results = await Promise.all(promises);

      let waveWinners = 0;
      for (const r of results) {
        waveArr.push(r.ms);
        if (r.out.error === null) {
          waveWinners++;
          highestCommitted = r.out.bid;
          currentLeader = r.out.leader;
          expectedPrice = r.out.next;
        } else if (r.out.outbid) {
          // Every losing bidder at the same price gets explicit Outbid + new state
          assert.ok(r.out.error.startsWith("Outbid"), r.out.error);
          assert.ok(r.out.expected > 0);
        }
      }
      assert.equal(waveWinners, 1, `Lot ${lot} wave ${wave} must have strictly 1 winning bidder`);
    }

    // Verify bids table is strictly ascending for this lot
    const sRoomId = (await db.query(`select id from public.rooms where code = $1`, [sCode])).rows[0].id;
    const bidRows = (await db.query(`select amount from public.bids where room_id = $1 and lot_index = $2 order by id asc`, [sRoomId, lot])).rows;
    assert.equal(bidRows.length, 3);
    for (let k = 1; k < bidRows.length; k++) {
      assert.ok(bidRows[k].amount > bidRows[k - 1].amount, "Bids must be strictly ascending");
    }
    assert.equal(bidRows[bidRows.length - 1].amount, highestCommitted);

    // Expire lot and race 5 callers to finalize_lot simultaneously
    await db.query(`update public.rooms set lot_ends_at = now() - interval '1 second' where id = $1`, [sRoomId]);
    const finRace = await Promise.all([
      rpc(db, users[0], `public.finalize_lot($1)`, [sCode]),
      rpc(db, users[1], `public.finalize_lot($1)`, [sCode]),
      rpc(db, users[2], `public.finalize_lot($1)`, [sCode]),
      rpc(db, users[3], `public.finalize_lot($1)`, [sCode]),
      rpc(db, users[4], `public.finalize_lot($1)`, [sCode]),
    ]);
    // Exactly ONE finalize closes the lot; others either see 'still_open' for next lot or 'done'!
    const closedCount = finRace.filter((r) => r.out.closed === true).length;
    assert.equal(closedCount, 1, "Multiple concurrent finalize_lot calls must close lot strictly once");
    if (currentLeader) winnersCount++;

    // Try bidding with stale amount right after lot close -> MUST be rejected!
    const postCloseBid = await rpc(db, users[9], `public.place_bid($1, $2, $3)`, [sCode, expectedPrice, `late-${lot}`]);
    assert.ok(postCloseBid.out.error !== null, "Bid on closed/moved price must be rejected");
  }

  // Final correctness invariants across all 100 lots!
  const sRoomId = (await db.query(`select id from public.rooms where code = $1`, [sCode])).rows[0].id;
  const negPurses = (await db.query(`select count(*)::int as c from public.room_teams where room_id = $1 and purse < 0`, [sRoomId])).rows[0].c;
  assert.equal(negPurses, 0, "No negative purses allowed");
  const dupSales = (await db.query(`select player_id, count(*)::int as c from public.squad_players where room_id = $1 group by player_id having count(*) > 1`, [sRoomId])).rows;
  assert.equal(dupSales.length, 0, "No duplicate sales allowed");
  const dupLots = (await db.query(`select lot_index, count(*)::int as c from public.squad_players where room_id = $1 group by lot_index having count(*) > 1`, [sRoomId])).rows;
  assert.equal(dupLots.length, 0, "Strictly 1 winner per lot");
  const totalSales = (await db.query(`select count(*)::int as c from public.squad_players where room_id = $1`, [sRoomId])).rows[0].c;
  assert.equal(totalSales, winnersCount);

  console.log("\n=== AFTER OPTIMIZATION BENCHMARK SUMMARY (Local PGlite Postgres 16) ===");
  console.log("get_room_static_state (bytes):", staticRes.bytes, "ms:", Number(staticRes.ms.toFixed(2)));
  console.log("get_room_dynamic_state (IPL 2027):", { ...stats(dynLat), bytes: stats(dynBytes) });
  console.log("get_team_squad lazy (CSK 18):", { ms: Number(squadLazy.ms.toFixed(2)), bytes: squadLazy.bytes });
  console.log("place_bid (optimized):", { ...stats(bidLat), bytes: stats(bidBytes), rtEventsPerBid: stats(bidEvents) });
  console.log("finalize_lot (optimized):", { ...stats(finLat), bytes: stats(finBytes), rtEventsPerClose: stats(finEvents) });
  console.log("Storm 10 concurrent bidders x 50 lots (1500 RPCs):", stats(storm10Lat));
  console.log("Storm 50 concurrent bidders x 50 lots (7500 RPCs):", stats(storm50Lat));
  console.log(`LOAD TEST PASSED: ${totalSales}/100 lots won uniquely, 0 negative purses, 0 duplicate sales.`);

  await db.close();
}

main().catch((e) => {
  console.error("LOAD TEST FAILED:", e);
  process.exit(1);
});

