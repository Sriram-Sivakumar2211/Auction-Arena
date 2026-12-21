# Auction Arena

Multiplayer cricket auction app on a **$0/month cloud architecture**:
- **Frontend**: Next.js (App Router) on Vercel Hobby
- **Database**: Supabase Free PostgreSQL
- **Auth**: Supabase Auth (Anonymous sign-in)
- **Multiplayer**: Supabase Realtime private Broadcast + Presence (`room:<code>`)
- **Bid validation**: Transactional PostgreSQL RPCs with `FOR UPDATE` row-level locking

## Game Modes

- **IPL 2027 (Real pre-auction state)**: All 10 official franchises with **181 retained/traded players** (e.g. CSK: 18, GT: 22, RCB: 20), exact pre-auction starting purses, and **all 295 eligible auction pool players** (68 + 227) sourced from official `iplt20.com/auction/2027` endpoints. Zero auction sold outcomes are preloaded. Player ratings and recent form (`2025/2026` window) come from open **Cricsheet IPL JSON** data under the Open Data Commons Attribution License (ODC-By); players with no IPL matches remain unrated (`null`, neutral prior `50`, `confidence = 0`).
- **Mega (Demo pool)**: Separate mode with **60 fictional demo players** and host-configurable custom rules (`purse`, `min/max squad`, `overseas limit`, `retentions`, `timer`, `extension`, and `bid increments`), clearly labeled **Custom rules (not official IPL rules)**.

## Required Database Migrations (run in exact order)

In Supabase Dashboard → **SQL Editor**, run each file in order:
1. [supabase/migrations/0001_auction_arena.sql](./supabase/migrations/0001_auction_arena.sql) — core schema, RLS, private Realtime policies, RPCs, and 60 demo `mega` players
2. [supabase/migrations/0002_phases_1_to_4.sql](./supabase/migrations/0002_phases_1_to_4.sql) — public/private lobbies, Quick Play, custom rules, ranking (`20/20/20/25/10/5`), confidence, explanations, and 6 awards
3. [supabase/migrations/0003_complete_ipl2027_and_form.sql](./supabase/migrations/0003_complete_ipl2027_and_form.sql) — all 181 retained/traded squads (`is_retained = true`), all 295 eligible pool players, real Cricsheet `2025/2026` recent form stats, and `recentFormIndex`-based ranking

## Quick Start (Local)

1. Copy `.env.example` to `.env.local` and add your Supabase URL & Publishable key.
2. Run migrations `0001`, `0002`, and `0003` in Supabase SQL Editor.
3. Run:
   ```bash
   npm install
   npm test
   npm run dev
   ```
4. Open `http://localhost:3000`.

See [DEPLOYMENT.md](./DEPLOYMENT.md) for full Supabase + Vercel deployment instructions, RLS setup, and free-tier notes.

## Node / Socket.IO Reference Build

`engine.ts`, `server.ts`, and `public/index.html` hold the standalone Node + Socket.IO build (uses `data/ipl2027.json` directly) and `engine.test.ts` runs unit tests against the pure auction engine.
