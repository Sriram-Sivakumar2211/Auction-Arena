# Auction Arena

Multiplayer cricket auction app migrated to a **$0/month cloud architecture**:
- **Frontend**: Next.js (App Router) on Vercel Hobby
- **Database**: Supabase Free PostgreSQL (`supabase/migrations/0001_auction_arena.sql`)
- **Auth**: Supabase Auth (Anonymous sign-in)
- **Multiplayer**: Supabase Realtime private Broadcast + Presence (`room:<code>`)
- **Bid validation**: Transactional PostgreSQL RPCs with `FOR UPDATE` row-level locking

## Quick Start

1. Copy `.env.example` to `.env.local` and add your Supabase URL & anon key.
2. Run `supabase/migrations/0001_auction_arena.sql` in your Supabase SQL Editor.
3. Run:
   ```bash
   npm install
   npm test
   npm run dev
   ```
4. Open `http://localhost:3000`.

See [DEPLOYMENT.md](./DEPLOYMENT.md) for full Supabase + Vercel deployment instructions, RLS setup, and free-tier notes.

## Legacy Reference

`server.ts` and `public/index.html` are kept only as the original Socket.IO prototype reference. The active app lives in `src/app/` and `src/lib/`. `engine.ts` and `engine.test.ts` remain pure unit-tested auction rules.
