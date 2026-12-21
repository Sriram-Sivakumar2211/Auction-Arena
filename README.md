# Auction Arena (core build)
Run: `npm install`, then `npm run dev`, then open http://localhost:3000 in two tabs. Test: `npm test`.

## Checklist
- [x] Rooms and codes, franchise selection, server-side bidding, timer extension, sold/unsold, purse and squad rules, rejoin, basic ranking
- [ ] Next.js, Tailwind and shadcn UI, landing page
- [ ] Supabase auth, database, persistence
- [ ] Public lobbies, Quick Play, invite links, ready status, AI franchises
- [ ] Verified IPL 2027 data and Mega Auction settings
- [ ] Recent form and value ratings, awards, sharing, leaderboard, admin
- [ ] Integration, end-to-end and responsive tests, deployment

## Architecture
Next.js (Vercel) -> Socket.IO Node server (persistent host) -> Supabase Postgres.
engine.ts holds pure auction rules, so it can move into the full stack unchanged.
