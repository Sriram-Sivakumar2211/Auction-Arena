# Auction Arena — $0/Month Cloud Deployment Guide

Architecture:
- **Frontend**: Next.js (App Router) on **Vercel Hobby** (Free)
- **Database**: **Supabase Free** PostgreSQL
- **Authentication**: **Supabase Auth** (Anonymous sign-in enabled for instant play)
- **Multiplayer**: **Supabase Realtime** private Broadcast + Presence channels
- **Bid validation**: PostgreSQL `SECURITY DEFINER` RPCs with `FOR UPDATE` row-level locking
- **Code hosting**: **GitHub Free**

> **Status note:** Do not treat this deployment as production-ready until multiplayer bidding, timer expiration, and reconnect sync have been tested on **two independent devices**.

---

## 1. Account Setup

1. Create a free **GitHub** account and push this repository.
2. Create a free **Supabase** account at https://supabase.com and create a new project on the **Free** plan.
3. Create a free **Vercel** account at https://vercel.com and connect your GitHub account.

---

## 2. Database Migrations (Run ALL 3 in order)

1. Open your Supabase project → **SQL Editor** → **+ New query**.
2. Run each migration file in exact order (each is idempotent and safe to re-run):
   1. `supabase/migrations/0001_auction_arena.sql` — core tables, RLS, private Realtime policies, RPCs, and 60 demo players for `Mega (Demo)` mode.
   2. `supabase/migrations/0002_phases_1_to_4.sql` — public/private rooms, `list_public_rooms`, `quick_play`, `set_room_visibility`, custom Mega Auction rules, ranking weights (`20/20/20/25/10/5`), explanations, and 6 awards.
   3. `supabase/migrations/0003_complete_ipl2027_and_form.sql` — all **181 retained/traded players** (`is_retained = true`), all **295 eligible IPL 2027 pool players**, real Cricsheet IPL `2025/2026` stats & `recentFormIndex`, and updated `create_room` / `compute_room_results` / `get_room_state`.
3. Verify in **Table Editor**:
   - `players` (`60` demo `mega` + `295` `replay_2027` pool + `181` `ipl2027_retained` = `536` rows)
   - `ipl2027_retained` (`181` rows across all 10 teams)
   - `rooms`, `room_teams`, `squad_players`, `bids`, `room_results`

Data provenance:
- Pre-auction squads, purses & pool: official `https://www.iplt20.com/auction/2027` pages/BFF (zero auction sold outcomes preloaded).
- Player statistics & recent form: [Cricsheet IPL JSON](https://cricsheet.org/downloads/) under the Open Data Commons Attribution License (ODC-By).

---

## 3. Authentication Configuration

1. In Supabase Dashboard → **Authentication** → **Providers** → **Anonymous Sign-Ins**:
   - Toggle **Enable Anonymous Sign-Ins** ON.
   - Click **Save**.
2. (Optional) Under **Authentication** → **URL Configuration**, add your Vercel URL (`https://your-app.vercel.app`) to **Site URL** and **Redirect URLs**.

---

## 4. Row Level Security (RLS) & Realtime Setup

The migration already enables RLS on all 6 tables and creates authorization policies on `realtime.messages` for private `room:<code>` channels.

Double-check in Supabase Dashboard:
1. **Database** → **Tables**: every table shows **RLS enabled**.
2. **Project Settings** → **API**: copy:
   - **Project URL** (`NEXT_PUBLIC_SUPABASE_URL`)
   - **anon public** key (`NEXT_PUBLIC_SUPABASE_ANON_KEY`)
   - Keep **service_role** key private; never prefix it with `NEXT_PUBLIC_` or expose it in client code.
3. **Realtime** is enabled by default for Broadcast and Presence.

---

## 5. Local Development

1. Copy `.env.example` to `.env.local` and fill in your Supabase URL and anon key.
2. Install dependencies:
   ```bash
   npm install
   ```
3. Run engine unit tests:
   ```bash
   npm test
   ```
4. Start Next.js:
   ```bash
   npm run dev
   ```
5. Open `http://localhost:3000` in two browser windows to test locally.

---

## 6. Vercel Hobby Deployment

1. Push your latest code to GitHub.
2. In Vercel → **Add New Project** → import your `Auction-Arena` GitHub repository.
3. Framework Preset: **Next.js** (auto-detected).
4. Add Environment Variables:
   - `NEXT_PUBLIC_SUPABASE_URL`
   - `NEXT_PUBLIC_SUPABASE_ANON_KEY`
   - (Only add `SUPABASE_SERVICE_ROLE_KEY` if you later add trusted server-only API routes.)
5. Click **Deploy**.
6. Your app will be live at a free `https://<project>.vercel.app` URL.

---

## 7. Post-Deployment Verification (Two Independent Devices)

Test on two separate devices (e.g., laptop + phone on mobile data):

1. Device A creates a **Mega Auction** room and picks a franchise.
2. Device B joins using the 6-digit code and picks a different franchise.
3. Confirm both devices show `Live • 2 online` (Presence).
4. Device A starts the auction.
5. Both devices tap **Bid** rapidly at the same time — only one bid should succeed for a given price; the other should receive `"The price moved. Bid again"` and sync to the new price.
6. Confirm bidding within the last 5 seconds extends the server deadline on both devices.
7. Let the timer reach `0s` — confirm the lot is marked SOLD/UNSOLD once, purse is deducted, and the next lot opens.
8. Refresh Device B mid-auction — confirm it automatically rejoins and syncs the exact current state.
9. Test creating a **2027 Replay** room independently from a Mega Auction room.
10. End the auction and confirm final rankings appear identically on both devices.

---

## 8. Free-Tier Limitations & Mitigations

- **Supabase Free pauses** after ~7 days of inactivity. Resume from the dashboard if paused.
- **Realtime quotas**: Free plan limits concurrent connections and monthly Broadcast messages. This app minimizes usage by:
  - Subscribing only to the active `room:<code>` channel.
  - Emitting a single compact Broadcast trigger event per committed DB change (no duplicate emits).
  - Unsubscribing automatically on leave/unmount.
- **Database size**: Avoid storing large player images in PostgreSQL; store optimized external/Storage URLs in `photo_url`.
- **Player fetches**: Use the paginated `searchPlayers` helper instead of fetching the entire `players` table.
- **Vercel Hobby**: Non-commercial personal projects with generous static/serverless limits.
