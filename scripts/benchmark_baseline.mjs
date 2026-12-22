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
  await db.exec(`select set_config('request.jwt.claim.sub', '${uid}', false);`);
  const t0 = performance.now();
  const res = await db.query(`select ${expr} as out`, params);
  const ms = performance.now() - t0;
  const out = res.rows[0].out;
  return { out, ms, bytes: Buffer.byteLength(JSON.stringify(out ?? null), "utf8") };
}

async function explainSql(db, uid, label, sql, params = []) {
  await db.exec(`select set_config('request.jwt.claim.sub', '${uid}', false);`);
  const res = await db.query(`EXPLAIN (ANALYZE, BUFFERS) ${sql}`, params);
  console.log(`\n--- EXPLAIN: ${label} ---`);
  for (const r of res.rows) console.log(r["QUERY PLAN"]);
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
  return db;
}

async function main() {
  const db = await setupDb();
  const TEAMS = ["CSK", "DC", "GT", "KKR", "LSG", "MI", "PBKS", "RCB", "RR", "SRH"];
  const users = [];
  for (let i = 1; i <= 10; i++) {
    const uid = `00000000-0000-4000-8000-${String(i).padStart(12, "0")}`;
    users.push(uid);
    await db.query(`insert into auth.users (id) values ($1) on conflict do nothing`, [uid]);
    await rpc(db, uid, `public.set_profile_name($1)`, [`Player${i}`]);
  }

  // Create IPL 2027 room (worst-case payload with 181 retained players across 10 squads)
  const created = await rpc(
    db,
    users[0],
    `public.create_room('replay_2027', false, 'Player1', $1::jsonb, 'Baseline IPL', 'classic')`,
    [JSON.stringify({ timerSec: 15, extendSec: 5 })]
  );
  const code = created.out.code;

  const joinLat = [];
  const pickLat = [];
  for (let i = 0; i < 10; i++) {
    if (i > 0) {
      const j = await rpc(db, users[i], `public.join_room($1, false)`, [code]);
      joinLat.push(j.ms);
    }
    const p = await rpc(db, users[i], `public.pick_team($1, $2)`, [code, TEAMS[i]]);
    pickLat.push(p.ms);
    await rpc(db, users[i], `public.set_ready($1, true)`, [code]);
  }

  await rpc(db, users[0], `public.start_auction($1)`, [code]);
  await db.exec(`delete from public.rate_limits`);

  // Measure get_room_state baseline (IPL 2027 room)
  const getStateLat = [];
  const getStateBytes = [];
  let state = (await rpc(db, users[0], `public.get_room_state($1)`, [code])).out;
  for (let i = 0; i < 20; i++) {
    const r = await rpc(db, users[i % 10], `public.get_room_state($1)`, [code]);
    getStateLat.push(r.ms);
    getStateBytes.push(r.bytes);
  }

  // Measure place_bid across 30 bids (bypassing 250ms client cooldown by rotating users, counting Realtime events)
  const bidLat = [];
  const bidBytes = [];
  const bidEvents = [];
  let curState = state;
  for (let i = 0; i < 30; i++) {
    const bidderIdx = i % 10;
    if (TEAMS[bidderIdx] === curState.leader) continue;
    const beforeEvt = Number((await db.query(`select count(*) as c from realtime.messages`)).rows[0].c);
    const b = await rpc(db, users[bidderIdx], `public.place_bid($1, $2)`, [code, curState.next]);
    const afterEvt = Number((await db.query(`select count(*) as c from realtime.messages`)).rows[0].c);
    bidLat.push(b.ms);
    bidBytes.push(b.bytes);
    bidEvents.push(afterEvt - beforeEvt);
    curState = (await rpc(db, users[0], `public.get_room_state($1)`, [code])).out;
  }

  // Force timer expiry and measure finalize_lot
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

  // EXPLAIN ANALYZE on core internal queries
  const roomRow = (await db.query(`select * from public.rooms where code = $1`, [code])).rows[0];
  await explainSql(db, users[0], "rooms lookup by code", `select * from public.rooms where code = $1`, [code]);
  await explainSql(db, users[0], "room_teams lookup by room_id + owner_id", `select * from public.room_teams where room_id = $1 and owner_id = $2`, [roomRow.id, users[0]]);
  await explainSql(db, users[0], "squad_players count + overseas join", `select count(*), count(*) filter (where p.overseas) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = $1 and sp.team_id = 'CSK'`, [roomRow.id]);
  await explainSql(db, users[0], "room_messages last row lookup", `select * from public.room_messages where room_id = $1 order by id desc limit 1`, [roomRow.id]);
  await explainSql(db, users[0], "place_bid(code, amount)", `select public.place_bid($1, $2)`, [code, 200]);

  // Also test Mega room (1017 players -> player_sets + get_room_state size)
  await db.exec(`delete from public.rate_limits`);
  const megaCreated = await rpc(db, users[0], `public.create_room('mega', false, 'Player1', $1::jsonb, 'Baseline Mega', 'classic')`, [JSON.stringify({ timerSec: 15 })]);
  for (let i = 0; i < 2; i++) {
    if (i > 0) await rpc(db, users[i], `public.join_room($1, false)`, [megaCreated.out.code]);
    await rpc(db, users[i], `public.pick_team($1, $2)`, [megaCreated.out.code, TEAMS[i]]);
    await rpc(db, users[i], `public.set_ready($1, true)`, [megaCreated.out.code]);
  }
  await rpc(db, users[0], `public.start_auction($1)`, [megaCreated.out.code]);
  const megaState = await rpc(db, users[0], `public.get_room_state($1)`, [megaCreated.out.code]);

  console.log("\n=== BASELINE BENCHMARK SUMMARY (Local PGlite Postgres 16) ===");
  console.log("join_room:", stats(joinLat));
  console.log("pick_team:", stats(pickLat));
  console.log("get_room_state (IPL 2027):", { ...stats(getStateLat), bytes: stats(getStateBytes) });
  console.log("get_room_state (Mega 1,017 pool sets):", { ms: Number(megaState.ms.toFixed(2)), bytes: megaState.bytes });
  console.log("place_bid:", { ...stats(bidLat), bytes: stats(bidBytes), rtEventsPerBid: stats(bidEvents) });
  console.log("finalize_lot:", { ...stats(finLat), bytes: stats(finBytes), rtEventsPerClose: stats(finEvents) });

  await db.close();
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
