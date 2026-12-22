# Auction Arena

Multiplayer IPL-style player auction game built with **Next.js (App Router)** and **Supabase** (Anonymous Auth, PostgreSQL RPCs, Row-Level Security, Realtime private Broadcast & Presence).

> Fan project — not affiliated with, endorsed by, or connected to the IPL or BCCI. Historical match statistics are derived from [Cricsheet](https://cricsheet.org/downloads/) under the Open Data Commons Attribution License (ODC-By).

## Game Modes

- **IPL 2027 (Pre-auction state)**: All 10 franchises with **181 retained/traded players**, exact pre-auction starting purses, and **295 eligible auction pool players** (68 + 227) sourced from official `iplt20.com/auction/2027` endpoints. Zero sold outcomes are preloaded. Stats and `2025/2026` form come from Cricsheet IPL JSON; players with no IPL matches remain unrated (`null`, neutral prior `50`, `confidence = 0`).
- **Mega Auction (Real 1,017-player pool)**: Separate `mega_real` pool containing **1,017 real players** derived from official IPL 2027 squads/pool plus Cricsheet IPL history (up to `2026-05-31`), grouped into role-based sets of ~6–10 players with per-room seeded randomization. Supports host presets (**Classic**, **Fast**, **Big purse**) and custom rules labeled **Custom rules (not official IPL rules)**. See [data/mega_data_quality_report.json](./data/mega_data_quality_report.json) for missing fields and source notes. Legacy 60 demo rows (`pool_type = 'mega'`) remain untouched so existing older rooms keep working.

## Environment Variables

Set these in `.env.local` for local runs (and in your runtime environment):

| Variable | Scope | Required | Description |
| --- | --- | --- | --- |
| `NEXT_PUBLIC_SUPABASE_URL` | Browser + Server | Yes | Supabase project URL |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | Browser + Server | Yes | Supabase Publishable (`anon`) key |
| `SUPABASE_SERVICE_ROLE_KEY` | Server only (never expose to client) | Optional | Privileged admin/maintenance key if running server-side tasks |

## Database Migrations (Run in Exact Order)

In Supabase Dashboard → **SQL Editor**, run each migration file in exact numeric order:

1. [supabase/migrations/0001_auction_arena.sql](./supabase/migrations/0001_auction_arena.sql) — core schema, RLS, private Realtime policies, initial RPCs, and 60 legacy demo `mega` players
2. [supabase/migrations/0002_phases_1_to_4.sql](./supabase/migrations/0002_phases_1_to_4.sql) — public/private lobbies, Quick Play, custom rules, ranking (`20/20/20/25/10/5`), confidence, explanations, and 6 awards
3. [supabase/migrations/0003_complete_ipl2027_and_form.sql](./supabase/migrations/0003_complete_ipl2027_and_form.sql) — 181 retained/traded squads (`is_retained = true`), 295 eligible IPL 2027 pool players, Cricsheet `2025/2026` form stats, and `recentFormIndex`-based ranking
4. [supabase/migrations/0004_core_fixes_identity_money.sql](./supabase/migrations/0004_core_fixes_identity_money.sql) — `format_money()`, profanity/impersonation validation, `profiles`, `rate_limits`, `room_members`, `room_messages`, kick/spectator RLS helpers, collapsed bid chat trigger helper, and additive columns on existing tables
5. [supabase/migrations/0005_mega_real_players.sql](./supabase/migrations/0005_mega_real_players.sql) — upserts all 1,017 real Mega pool players (`pool_type = 'mega_real'`, IDs `500001+`) without modifying legacy `mega` rows
6. [supabase/migrations/0006_rpcs_sets_optout_controls.sql](./supabase/migrations/0006_rpcs_sets_optout_controls.sql) — identity RPCs, role-based seeded player sets, Not interested opt-out & auto-close, pause/resume/skip/kick/ready/host transfer/rematch, live chat + rate limits, claimed-only Mega rankings & unclaimed separation in IPL 2027, min-squad warnings, `auto_close_expired_lots()`, and shareable `get_public_results()`
7. [supabase/migrations/0007_perf_hotpath_patches_idempotency.sql](./supabase/migrations/0007_perf_hotpath_patches_idempotency.sql) — composite partial hot-path indexes, cached team squad/overseas counters, `bid_requests` client idempotency key, single-event `lot_patch`/`lot_closed`/`optout_patch` Broadcasts, explicit `"Outbid — next bid is now ..."` conflict response, and split `get_room_static_state` / `get_room_dynamic_state` / lazy `get_team_squad` RPCs
8. [supabase/migrations/0008_unsold_jumpbid_cleanup_single_events.sql](./supabase/migrations/0008_unsold_jumpbid_cleanup_single_events.sql) — unsold tracking & `start_accelerated_round()`, server-validated jump bids (`+₹50 L`/`+₹1 Cr`/`+₹2 Cr`, max `+₹10 Cr`), single-event broadcasts on secondary host/lobby RPCs, and restricted `cleanup_old_auction_data()` DB hygiene RPC
9. [supabase/migrations/0009_mega_era_and_unrated_awards.sql](./supabase/migrations/0009_mega_era_and_unrated_awards.sql) — `era` column (`active`/`classic`: 593 active, 424 classic), `include_classic` host toggle placing classic sets strictly after active sets with `"Includes past players"` label, and award guards preventing unrated neutral-50 players from earning awards

All migrations `0004`–`0009` are idempotent (`if not exists`, `create or replace`, `add column if not exists`) and preserve existing rooms and data.

## Optional Supabase Scheduled Jobs (`pg_cron`)

```sql
create extension if not exists pg_cron;

select cron.schedule(
  'close-expired-lots',
  '* * * * *',
  $$select public.auto_close_expired_lots();$$
);

select cron.schedule(
  'cleanup-old-auctions',
  '0 3 * * *',
  $$select public.cleanup_old_auction_data(30);$$
);
```

## Scripts & Verification

```bash
npm install
npm test
npm run dev
```

To run the full PostgreSQL migration & multiplayer simulation harness (applies `0001`–`0006`, re-applies `0004`–`0006` idempotently, verifies pools, formatting, profiles, shuffled room orders, kicks, opt-outs, chat rate limits, simultaneous/stale bids, pause/resume, expiry auto-close, rankings, awards, public results, and rematch):

```bash
PGLITE_PATH=/path/to/node_modules/@electric-sql/pglite node scripts/simulate_postgres.mjs
```

## Legacy Node / Socket.IO Files

`legacy/engine.ts`, `legacy/server.ts`, and `legacy/index.html` hold the archived standalone Node + Socket.IO reference build (`data/ipl2027.json`). `legacy/engine.test.ts` tests the pure engine alongside `src/lib/format.test.ts` (money boundaries, validators, squad needs, country codes, Best Playing XI, and CSV export). GitHub Actions CI (`.github/workflows/ci.yml`) runs TypeScript checking, unit tests, production Next.js build, and PGlite simulation/concurrency tests on every push and PR to `main`.
