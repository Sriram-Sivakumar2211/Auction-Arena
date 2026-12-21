-- Auction Arena: Migration 0003 — Complete IPL 2027 Pre-Auction Data & Real Recent Form (Idempotent)
-- Fixes:
--   1. Loads ALL 181 retained/traded players across all 10 franchises (e.g. CSK: 18, GT: 22, RCB: 20).
--      create_room('replay_2027', ...) pre-populates squad_players with is_retained = true, so
--      squad size, overseas limits, minimum-squad reserve, and rankings are ALL accurate.
--   2. Loads ALL 295 official eligible auction pool players (68 + 227, partial = false, zero sold outcomes).
--   3. Loads real Cricsheet IPL JSON stats (ODC-By, 1243 matches, latest 2026-05-31,
--      recent window 2025/2026). Missing stats stay NULL with confidence = 0.
--   4. Fixes compute_room_results so recent_form uses stats->>'recentFormIndex' separately from rating.

-- ============================================================================
-- 1. SCHEMA ADDITIONS
-- ============================================================================
alter table public.squad_players add column if not exists is_retained boolean not null default false;
alter table public.squad_players drop constraint if exists squad_players_price_check;
alter table public.squad_players add constraint squad_players_price_check check (price >= 0);

create table if not exists public.ipl2027_retained (
  team_id           text not null check (team_id in ('CSK','DC','GT','KKR','LSG','MI','PBKS','RR','RCB','SRH')),
  player_id         bigint not null references public.players (id) on delete cascade,
  retention_price_l integer not null check (retention_price_l >= 0),
  acquisition_type  text not null default 'retained' check (acquisition_type in ('retained', 'traded')),
  primary key (team_id, player_id)
);

alter table public.ipl2027_retained enable row level security;
drop policy if exists "ipl2027_retained_select_authenticated" on public.ipl2027_retained;
create policy "ipl2027_retained_select_authenticated"
  on public.ipl2027_retained for select to authenticated using (true);

-- Ensure players.pool_type allows 'ipl2027_retained'
alter table public.players drop constraint if exists players_pool_type_check;
alter table public.players add constraint players_pool_type_check
  check (pool_type in ('standard', 'replay_2027', 'mega', 'ipl2027_retained'));

-- ============================================================================
-- 2. UPSERT ALL 295 OFFICIAL IPL 2027 ELIGIBLE AUCTION POOL PLAYERS
--    (Zero sold outcomes / winning bids / RTM outcomes included)
-- ============================================================================
insert into public.players (id, name, role, overseas, base_price, rating, pool_type, verified, nationality, capped, set_number, confidence, stats)
values
  (100038, 'Karun Nair', 'BAT', false, 75, 56, 'replay_2027', true, 'India', true, 1, 0.93, '{"matches":86,"recentMatches":10,"battingIndex":50.1,"recentFormIndex":69.7,"runs":1712,"strikeRate":131.3,"wickets":0,"recentRuns":216,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100065, 'Shimron Hetmyer', 'BAT', true, 200, 46, 'replay_2027', true, 'West Indies', true, 1, 0.94, '{"matches":94,"recentMatches":22,"battingIndex":55.9,"recentFormIndex":43.7,"runs":1566,"strikeRate":149.3,"wickets":0,"recentRuns":323,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158024, 'Devon Conway', 'BAT', true, 200, 57, 'replay_2027', true, 'New Zealand', true, 1, 0.83, '{"matches":29,"recentMatches":6,"battingIndex":83,"recentFormIndex":56.6,"runs":1080,"strikeRate":139.7,"wickets":0,"recentRuns":156,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (159798, 'Mayank Agarwal', 'BAT', false, 75, 54, 'replay_2027', true, 'India', true, 1, 0.94, '{"matches":130,"recentMatches":4,"battingIndex":51.9,"recentFormIndex":64.2,"runs":2764,"strikeRate":133.8,"wickets":0,"recentRuns":95,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (217250, 'Sineth Jayawardena', 'BAT', true, 75, null, 'replay_2027', true, 'Sri Lanka', true, 1, 0, null),
  (100090, 'Dian Forrester', 'AR', true, 75, null, 'replay_2027', true, 'South Africa', true, 2, 0, null),
  (100161, 'Rachin Ravindra', 'BAT', true, 200, 50, 'replay_2027', true, 'New Zealand', true, 2, 0.79, '{"matches":18,"recentMatches":8,"battingIndex":59.9,"bowlingIndex":63,"recentFormIndex":51.2,"runs":413,"strikeRate":143.9,"wickets":0,"economy":3.5,"recentRuns":191,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158064, 'Deepak Hooda', 'AR', false, 75, 23, 'replay_2027', true, 'India', true, 2, 0.94, '{"matches":125,"recentMatches":7,"battingIndex":35.9,"bowlingIndex":27.3,"recentFormIndex":10,"runs":1497,"strikeRate":127.6,"wickets":10,"economy":8.64,"recentRuns":31,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158081, 'Nathan Smith', 'AR', true, 100, null, 'replay_2027', true, 'New Zealand', true, 2, 0, null),
  (159748, 'Duan Jansen', 'AR', true, 100, 46, 'replay_2027', true, 'South Africa', true, 2, 0.11, '{"matches":1,"recentMatches":0,"bowlingIndex":11.3,"runs":0,"wickets":1,"economy":13.25,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (159787, 'Ben Stokes', 'AR', true, 200, 63, 'replay_2027', true, 'England', true, 2, 0.85, '{"matches":45,"recentMatches":0,"battingIndex":51.4,"bowlingIndex":43.3,"runs":935,"strikeRate":134,"wickets":28,"economy":8.64,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (191337, 'Shamar Springer', 'AR', true, 75, null, 'replay_2027', true, 'West Indies', true, 2, 0, null),
  (100168, 'Rahul Tripathi', 'BAT', false, 75, 32, 'replay_2027', true, 'India', true, 3, 0.93, '{"matches":100,"recentMatches":5,"battingIndex":56.7,"recentFormIndex":10,"runs":2291,"strikeRate":137.8,"wickets":0,"economy":12,"recentRuns":55,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100226, 'Connor Esterhuizen', 'WK', true, 75, null, 'replay_2027', true, 'South Africa', true, 3, 0, null),
  (158033, 'Shai Hope', 'WK', true, 200, 48, 'replay_2027', true, 'West Indies', true, 3, 0.53, '{"matches":9,"recentMatches":0,"battingIndex":59.5,"runs":183,"strikeRate":150,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158040, 'Rahmanullah Gurbaz', 'WK', true, 200, 40, 'replay_2027', true, 'Afghanistan', true, 3, 0.76, '{"matches":18,"recentMatches":5,"battingIndex":49.5,"recentFormIndex":43.7,"runs":363,"strikeRate":134.9,"wickets":0,"recentRuns":74,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (217350, 'Sam Harper', 'WK', true, 75, null, 'replay_2027', true, 'Australia', true, 3, 0, null),
  (100028, 'Jaydev Unadkat', 'BOWL', false, 100, 67, 'replay_2027', true, 'India', true, 4, 0.94, '{"matches":116,"recentMatches":11,"battingIndex":17.7,"bowlingIndex":49.7,"recentFormIndex":66.3,"runs":201,"strikeRate":118.9,"wickets":114,"economy":8.94,"recentRuns":4,"recentWickets":15,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100062, 'Tushar Deshpande', 'BOWL', false, 100, 38, 'replay_2027', true, 'India', true, 4, 0.91, '{"matches":53,"recentMatches":17,"battingIndex":34.9,"bowlingIndex":40.9,"recentFormIndex":21.4,"runs":54,"strikeRate":150,"wickets":55,"economy":10.11,"recentRuns":33,"recentWickets":13,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100118, 'Trent Boult', 'BOWL', true, 200, 61, 'replay_2027', true, 'New Zealand', true, 4, 0.95, '{"matches":124,"recentMatches":21,"battingIndex":10,"bowlingIndex":60,"recentFormIndex":49.7,"runs":93,"strikeRate":109.4,"wickets":145,"economy":8.51,"recentRuns":10,"recentWickets":24,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100120, 'Deepak Chahar', 'BOWL', false, 200, 52, 'replay_2027', true, 'India', true, 4, 0.94, '{"matches":103,"recentMatches":22,"battingIndex":29.8,"bowlingIndex":53.3,"recentFormIndex":38.8,"runs":142,"strikeRate":137.9,"wickets":96,"economy":8.3,"recentRuns":62,"recentWickets":19,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100146, 'Akash Deep', 'BOWL', false, 100, 28, 'replay_2027', true, 'India', true, 4, 0.74, '{"matches":14,"recentMatches":6,"battingIndex":52.8,"bowlingIndex":13.8,"recentFormIndex":10,"runs":25,"strikeRate":178.6,"wickets":10,"economy":11.83,"recentRuns":6,"recentWickets":3,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100154, 'Matheesha Pathirana', 'BOWL', true, 200, 57, 'replay_2027', true, 'Sri Lanka', true, 4, 0.87, '{"matches":33,"recentMatches":13,"bowlingIndex":67.8,"recentFormIndex":40.2,"runs":0,"wickets":47,"economy":8.66,"recentRuns":0,"recentWickets":13,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100249, 'Avesh Khan', 'BOWL', false, 200, 49, 'replay_2027', true, 'India', true, 4, 0.93, '{"matches":82,"recentMatches":20,"battingIndex":38.3,"bowlingIndex":51.8,"recentFormIndex":33.7,"runs":68,"strikeRate":158.1,"wickets":93,"economy":9.28,"recentRuns":27,"recentWickets":19,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100260, 'Anrich Nortje', 'BOWL', true, 200, 38, 'replay_2027', true, 'South Africa', true, 4, 0.87, '{"matches":49,"recentMatches":3,"battingIndex":10,"bowlingIndex":57.5,"recentFormIndex":10,"runs":49,"strikeRate":98,"wickets":61,"economy":9.09,"recentRuns":0,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100123, 'Allah Mohammad Ghazanfar', 'BOWL', true, 150, 59, 'replay_2027', true, 'Afghanistan', true, 5, 0.77, '{"matches":11,"recentMatches":11,"bowlingIndex":53.4,"recentFormIndex":53.4,"runs":2,"strikeRate":66.7,"wickets":15,"economy":10.02,"recentRuns":2,"recentWickets":15,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158028, 'Maheesh Theekshana', 'BOWL', true, 100, 54, 'replay_2027', true, 'Sri Lanka', true, 5, 0.87, '{"matches":38,"recentMatches":11,"battingIndex":10,"bowlingIndex":54.2,"recentFormIndex":42.6,"runs":17,"strikeRate":50,"wickets":36,"economy":8.27,"recentRuns":10,"recentWickets":11,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158102, 'Arab Gul', 'BOWL', true, 75, null, 'replay_2027', true, 'Afghanistan', true, 5, 0, null),
  (160005, 'Mujeeb Ur Rahman', 'BOWL', true, 200, 39, 'replay_2027', true, 'Afghanistan', true, 5, 0.73, '{"matches":20,"recentMatches":1,"battingIndex":10,"bowlingIndex":55.4,"recentFormIndex":10,"runs":12,"strikeRate":80,"wickets":20,"economy":8.34,"recentRuns":0,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100042, 'Sahil Parakh', 'BAT', false, 30, 44, 'replay_2027', true, 'India', false, 6, 0.56, '{"matches":4,"recentMatches":4,"battingIndex":38.1,"recentFormIndex":38.1,"runs":46,"strikeRate":139.4,"wickets":0,"recentRuns":46,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100046, 'Nitish Rana', 'BAT', false, 50, 57, 'replay_2027', true, 'India', false, 6, 0.95, '{"matches":127,"recentMatches":20,"battingIndex":60,"bowlingIndex":26.6,"recentFormIndex":66.5,"runs":3078,"strikeRate":137.7,"wickets":10,"economy":9.03,"recentRuns":442,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100127, 'Mahipal Lomror', 'BAT', false, 40, 45, 'replay_2027', true, 'India', false, 6, 0.83, '{"matches":40,"recentMatches":0,"battingIndex":45.2,"bowlingIndex":21.6,"runs":527,"strikeRate":141.3,"wickets":1,"economy":8.47,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100239, 'Shahrukh Khan', 'BAT', false, 30, 58, 'replay_2027', true, 'India', false, 6, 0.9, '{"matches":58,"recentMatches":8,"battingIndex":46.4,"recentFormIndex":76.6,"runs":746,"strikeRate":137.4,"wickets":0,"economy":18,"recentRuns":161,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100270, 'Himmat Singh', 'BAT', false, 30, 46, 'replay_2027', true, 'India', false, 6, 0.74, '{"matches":9,"recentMatches":9,"battingIndex":45.5,"recentFormIndex":45.5,"runs":92,"strikeRate":133.3,"wickets":0,"recentRuns":92,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158105, 'Yash Dhull', 'BAT', false, 30, 40, 'replay_2027', true, 'India', false, 6, 0.33, '{"matches":4,"recentMatches":0,"battingIndex":10,"runs":16,"strikeRate":69.6,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158124, 'Pukhraj Mann', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 6, 0, null),
  (160092, 'Uday Saharan', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 6, 0, null),
  (100111, 'Prashant Veer', 'BAT', false, 30, 46, 'replay_2027', true, 'India', false, 7, 0.65, '{"matches":6,"recentMatches":6,"battingIndex":45.5,"bowlingIndex":10,"recentFormIndex":45.5,"runs":90,"strikeRate":134.3,"wickets":0,"economy":12.5,"recentRuns":90,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100116, 'Krish Bhagat', 'BAT', false, 30, 35, 'replay_2027', true, 'India', false, 7, 0.48, '{"matches":3,"recentMatches":3,"battingIndex":10,"bowlingIndex":10,"recentFormIndex":10,"runs":10,"strikeRate":47.6,"wickets":0,"economy":10.5,"recentRuns":10,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100195, 'Nehal Wadhera', 'BAT', false, 30, 50, 'replay_2027', true, 'India', false, 7, 0.91, '{"matches":45,"recentMatches":25,"battingIndex":54.5,"bowlingIndex":24.6,"recentFormIndex":53.6,"runs":784,"strikeRate":140,"wickets":0,"economy":7.76,"recentRuns":434,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158159, 'Manvanth Kumar', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 7, 0, null),
  (158236, 'Khilan Patel', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 7, 0, null),
  (158256, 'M Hemanth Reddy', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 7, 0, null),
  (217251, 'Sukhdeep Singh Bajwa', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 7, 0, null),
  (217252, 'Vikalp Tiwari', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 7, 0, null),
  (100044, 'Abishek Porel', 'WK', false, 40, 46, 'replay_2027', true, 'India', false, 8, 0.89, '{"matches":36,"recentMatches":18,"battingIndex":61.4,"recentFormIndex":58.9,"runs":769,"strikeRate":145.4,"wickets":0,"recentRuns":409,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100080, 'Ravi Singh', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 8, 0, '{"matches":1,"recentMatches":1,"runs":4,"strikeRate":200,"wickets":0,"recentRuns":4,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100145, 'Tejasvi Dahiya', 'WK', false, 30, 36, 'replay_2027', true, 'India', false, 8, 0.38, '{"matches":2,"recentMatches":2,"battingIndex":10,"recentFormIndex":10,"runs":12,"strikeRate":80,"wickets":0,"recentRuns":12,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158135, 'Yash Dalal', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 8, 0, null),
  (158166, 'Siddharth Joon', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 8, 0, null),
  (158167, 'Bipin Saurabh', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 8, 0, null),
  (159587, 'Mohammed Azharuddeen', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 8, 0, null),
  (217253, 'SDNV Prasad', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 8, 0, null),
  (100027, 'Onkar Tarmale', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 9, 0, null),
  (100124, 'Mohammed Izhar', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 9, 0, null),
  (100272, 'Naman Tiwari', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 9, 0, null),
  (158117, 'Raj Limbani', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 9, 0, null),
  (158141, 'Satyanarayana Raju', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 9, 0, null),
  (158171, 'Money Grewal', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 9, 0, null),
  (158176, 'Abhilash Shetty', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 9, 0, null),
  (191388, 'Pratyush Kumar', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 9, 0, null),
  (100130, 'Mayank Markande', 'BOWL', false, 30, 34, 'replay_2027', true, 'India', false, 10, 0.85, '{"matches":40,"recentMatches":3,"battingIndex":10.7,"bowlingIndex":45.4,"recentFormIndex":10,"runs":48,"strikeRate":114.3,"wickets":37,"economy":9.16,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100203, 'Satvik Deswal', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 10, 0, null),
  (158119, 'Shivam Shukla', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 10, 0, null),
  (158120, 'Kumar Kartikeya', 'BOWL', false, 30, 43, 'replay_2027', true, 'India', false, 10, 0.73, '{"matches":16,"recentMatches":4,"battingIndex":10,"bowlingIndex":43.6,"recentFormIndex":24.8,"runs":12,"strikeRate":70.6,"wickets":12,"economy":8.66,"recentRuns":3,"recentWickets":2,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158145, 'Kartik Chadha', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 10, 0, null),
  (158148, 'Bailapudi Yeswanth', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 10, 0, null),
  (217254, 'Badal Rawat', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 10, 0, null),
  (217255, 'Gurdeep Singh Sodhi', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 10, 0, null),
  (158035, 'Tom Curran', 'AR', true, 200, 43, 'replay_2027', true, 'England', true, 11, 0.62, '{"matches":13,"recentMatches":0,"battingIndex":26.6,"bowlingIndex":32.9,"runs":127,"strikeRate":118.7,"wickets":13,"economy":10.84,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158052, 'Wiaan Mulder', 'AR', true, 200, null, 'replay_2027', true, 'South Africa', true, 11, 0, null),
  (158103, 'Nikhil Chaudhary', 'AR', true, 100, null, 'replay_2027', true, 'Australia', true, 11, 0, null),
  (159515, 'Keemo Paul', 'AR', true, 150, 47, 'replay_2027', true, 'West Indies', true, 11, 0.5, '{"matches":8,"recentMatches":0,"battingIndex":10,"bowlingIndex":56.5,"runs":18,"strikeRate":75,"wickets":9,"economy":8.72,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (160014, 'Dan Lawrence', 'AR', true, 200, null, 'replay_2027', true, 'England', true, 11, 0, null),
  (217256, 'James Coles', 'AR', true, 75, null, 'replay_2027', true, 'England', true, 11, 0, null),
  (100019, 'Shivam Mavi', 'BOWL', false, 75, 56, 'replay_2027', true, 'India', true, 12, 0.8, '{"matches":32,"recentMatches":0,"battingIndex":10,"bowlingIndex":49.9,"runs":51,"strikeRate":91.1,"wickets":30,"economy":8.71,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100076, 'Kuldeep Sen', 'BOWL', false, 75, 55, 'replay_2027', true, 'India', true, 12, 0.6, '{"matches":12,"recentMatches":0,"bowlingIndex":49.8,"runs":0,"strikeRate":0,"wickets":14,"economy":9.63,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100098, 'Spencer Johnson', 'BOWL', true, 200, 31, 'replay_2027', true, 'Australia', true, 12, 0.74, '{"matches":12,"recentMatches":7,"battingIndex":10,"bowlingIndex":22.5,"recentFormIndex":11.2,"runs":8,"strikeRate":66.7,"wickets":7,"economy":10.33,"recentRuns":2,"recentWickets":3,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100170, 'Umran Malik', 'BOWL', false, 75, 56, 'replay_2027', true, 'India', true, 12, 0.76, '{"matches":26,"recentMatches":0,"battingIndex":29.5,"bowlingIndex":50.1,"runs":23,"strikeRate":143.8,"wickets":29,"economy":9.4,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158078, 'Shamar Joseph', 'BOWL', true, 75, 47, 'replay_2027', true, 'West Indies', true, 12, 0.11, '{"matches":1,"recentMatches":0,"bowlingIndex":10,"runs":0,"wickets":0,"economy":11.75,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (217257, 'Mahli Beardman', 'BOWL', true, 200, null, 'replay_2027', true, 'Australia', true, 12, 0, null),
  (217258, 'Sonny Baker', 'BOWL', true, 200, null, 'replay_2027', true, 'England', true, 12, 0, null),
  (100209, 'Vihaan Malhotra', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 13, 0, null),
  (158106, 'Abhinav Manohar', 'BAT', false, 30, 31, 'replay_2027', true, 'India', false, 13, 0.83, '{"matches":27,"recentMatches":8,"battingIndex":33.4,"recentFormIndex":13.6,"runs":292,"strikeRate":124.3,"wickets":0,"recentRuns":61,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158108, 'Atharva Taide', 'BAT', false, 30, 49, 'replay_2027', true, 'India', false, 13, 0.59, '{"matches":10,"recentMatches":1,"battingIndex":66.9,"recentFormIndex":43.8,"runs":260,"strikeRate":146.9,"wickets":0,"economy":24,"recentRuns":13,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158209, 'Balasubramaniam Sachin', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 13, 0, null),
  (159404, 'Ashwin Hebbar', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 13, 0, null),
  (217259, 'Aaryavir Sehwag', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 13, 0, null),
  (217260, 'Kodimela Himateja', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 13, 0, null),
  (217261, 'Shikhar Mohan', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 13, 0, null),
  (100059, 'Emanjot Singh Chahal', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 14, 0, null),
  (100082, 'Yudhvir Singh', 'BOWL', false, 30, 39, 'replay_2027', true, 'India', false, 14, 0.65, '{"matches":9,"recentMatches":4,"battingIndex":26.9,"bowlingIndex":27.5,"recentFormIndex":23.3,"runs":22,"strikeRate":137.5,"wickets":8,"economy":11,"recentRuns":0,"recentWickets":4,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100221, 'Mangesh Yadav', 'BOWL', false, 30, 35, 'replay_2027', true, 'India', false, 14, 0.7, '{"matches":10,"recentMatches":6,"bowlingIndex":35.6,"recentFormIndex":10,"runs":5,"strikeRate":100,"wickets":9,"economy":10.15,"recentRuns":5,"recentWickets":2,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158113, 'Sanvir Singh', 'AR', false, 30, 35, 'replay_2027', true, 'India', false, 14, 0.43, '{"matches":6,"recentMatches":0,"battingIndex":14.1,"runs":25,"strikeRate":119,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158194, 'Karan Lal', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 14, 0, null),
  (191611, 'Nachiket Bhute', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 14, 0, null),
  (217262, 'Md Kounain Quraishi', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 14, 0, null),
  (217263, 'Samant Jakhar', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 14, 0, null),
  (100113, 'Ruchit Ahir', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 15, 0, null),
  (100131, 'Robin Minz', 'BAT', false, 30, 33, 'replay_2027', true, 'India', false, 15, 0.56, '{"matches":4,"recentMatches":4,"battingIndex":10,"recentFormIndex":10,"runs":12,"strikeRate":63.2,"wickets":0,"recentRuns":12,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158137, 'Kunal Singh Rathore', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 15, 0, '{"matches":1,"recentMatches":1,"runs":0,"strikeRate":0,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158149, 'Kunal Chandela', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 15, 0, null),
  (159442, 'Aryan Juyal', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 15, 0, null),
  (159657, 'Harvik Desai', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 15, 0, null),
  (217264, 'Andries Gous', 'WK', true, 50, null, 'replay_2027', true, 'USA', false, 15, 0, null),
  (217265, 'Harvansh Pangalia', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 15, 0, null),
  (100241, 'Ishant Sharma', 'BOWL', false, 50, 36, 'replay_2027', true, 'India', false, 16, 0.94, '{"matches":117,"recentMatches":7,"battingIndex":10,"bowlingIndex":48.7,"recentFormIndex":14.4,"runs":57,"strikeRate":82.6,"wickets":96,"economy":8.38,"recentRuns":0,"recentWickets":4,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158072, 'Chetan Sakariya', 'BOWL', false, 30, 38, 'replay_2027', true, 'India', false, 16, 0.73, '{"matches":20,"recentMatches":1,"battingIndex":10,"bowlingIndex":52.9,"recentFormIndex":10,"runs":20,"strikeRate":64.5,"wickets":20,"economy":8.62,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158118, 'Simarjeet Singh', 'BOWL', false, 30, 34, 'replay_2027', true, 'India', false, 16, 0.71, '{"matches":14,"recentMatches":4,"battingIndex":10,"bowlingIndex":32.8,"recentFormIndex":10,"runs":10,"strikeRate":66.7,"wickets":11,"economy":10,"recentRuns":3,"recentWickets":2,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158207, 'Safvan Patel', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 16, 0, null),
  (159667, 'M Nidheesh', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 16, 0, null),
  (217266, 'Harsh Raj', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 16, 0, null),
  (217267, 'Rishabh Rajput', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 16, 0, null),
  (217268, 'Vivek Shelar', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 16, 0, null),
  (100015, 'Amit Kumar', 'BOWL', false, 30, 61, 'replay_2027', true, 'India', false, 17, 0.76, '{"matches":10,"recentMatches":10,"bowlingIndex":57.1,"recentFormIndex":57.1,"runs":1,"strikeRate":16.7,"wickets":17,"economy":10.95,"recentRuns":1,"recentWickets":17,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100075, 'Vignesh Puthur', 'BAT', false, 30, 51, 'replay_2027', true, 'India', false, 17, 0.61, '{"matches":5,"recentMatches":5,"bowlingIndex":56,"recentFormIndex":56,"runs":0,"wickets":6,"economy":9.08,"recentRuns":0,"recentWickets":6,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100186, 'Vishal Nishad', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 17, 0, null),
  (158146, 'Mohit Rathee', 'BOWL', false, 30, 47, 'replay_2027', true, 'India', false, 17, 0.11, '{"matches":1,"recentMatches":0,"bowlingIndex":10,"runs":1,"strikeRate":50,"wickets":0,"economy":14.5,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158184, 'Jhathavedh Subramanyan', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 17, 0, null),
  (217269, 'Karthik B Nair', 'BOWL', false, 30, 75, 'replay_2027', true, 'India', false, 17, 0.93, '{"matches":86,"recentMatches":10,"battingIndex":50.1,"recentFormIndex":69.7,"runs":1712,"strikeRate":131.3,"wickets":0,"recentRuns":216,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (217270, 'Rahul Bhutra', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 17, 0, null),
  (217271, 'Rohan Bhutra', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 17, 0, null),
  (158048, 'Roston Chase', 'AR', true, 75, null, 'replay_2027', true, 'West Indies', true, 18, 0, null),
  (158056, 'Daniel Sams', 'AR', true, 150, 42, 'replay_2027', true, 'Australia', true, 18, 0.67, '{"matches":16,"recentMatches":0,"battingIndex":10,"bowlingIndex":47.5,"runs":44,"strikeRate":100,"wickets":14,"economy":8.72,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (159800, 'Mohammad Nabi', 'AR', true, 100, 60, 'replay_2027', true, 'Afghanistan', true, 18, 0.75, '{"matches":24,"recentMatches":0,"battingIndex":42.2,"bowlingIndex":51,"runs":221,"strikeRate":145.4,"wickets":15,"economy":7.44,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (159907, 'Matthew Forde', 'AR', true, 125, null, 'replay_2027', true, 'West Indies', true, 18, 0, null),
  (217272, 'Nqobani Mokoena', 'AR', true, 75, null, 'replay_2027', true, 'South Africa', true, 18, 0, null),
  (100005, 'Gerald Coetzee', 'BOWL', true, 200, 37, 'replay_2027', true, 'South Africa', true, 19, 0.71, '{"matches":14,"recentMatches":4,"battingIndex":10,"bowlingIndex":39.7,"recentFormIndex":14.3,"runs":31,"strikeRate":93.9,"wickets":15,"economy":10.37,"recentRuns":17,"recentWickets":2,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100018, 'Dilshan Madushanka', 'BOWL', true, 75, 52, 'replay_2027', true, 'Sri Lanka', true, 19, 0.24, '{"matches":1,"recentMatches":1,"bowlingIndex":49.5,"recentFormIndex":49.5,"runs":0,"wickets":1,"economy":9,"recentRuns":0,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100070, 'Adam Milne', 'BOWL', true, 200, 36, 'replay_2027', true, 'New Zealand', true, 19, 0.61, '{"matches":11,"recentMatches":1,"battingIndex":10,"bowlingIndex":29.9,"recentFormIndex":10,"runs":25,"strikeRate":80.6,"wickets":7,"economy":9.73,"recentRuns":2,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100151, 'Blessing Muzarabani', 'BOWL', true, 75, 61, 'replay_2027', true, 'Zimbabwe', true, 19, 0.38, '{"matches":2,"recentMatches":2,"bowlingIndex":70.1,"recentFormIndex":70.1,"runs":0,"wickets":4,"economy":10.71,"recentRuns":0,"recentWickets":4,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158034, 'Will O''Rourke', 'BOWL', true, 200, 55, 'replay_2027', true, 'New Zealand', true, 19, 0.48, '{"matches":3,"recentMatches":3,"bowlingIndex":51.5,"recentFormIndex":51.5,"runs":0,"wickets":6,"economy":12.77,"recentRuns":0,"recentWickets":6,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158042, 'Umesh Yadav', 'BOWL', false, 100, 61, 'replay_2027', true, 'India', true, 19, 0.95, '{"matches":148,"recentMatches":0,"battingIndex":10,"bowlingIndex":53.2,"runs":208,"strikeRate":103.5,"wickets":144,"economy":8.51,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158054, 'Fazalhaq Farooqi', 'BOWL', true, 200, 31, 'replay_2027', true, 'Afghanistan', true, 19, 0.71, '{"matches":12,"recentMatches":5,"battingIndex":10,"bowlingIndex":19.6,"recentFormIndex":10,"runs":5,"strikeRate":33.3,"wickets":6,"economy":10.32,"recentRuns":2,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (159720, 'Ottneil Baartman', 'BOWL', true, 100, null, 'replay_2027', true, 'South Africa', true, 19, 0, null),
  (100035, 'Ajay Mandal', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 20, 0, null),
  (158107, 'Anmolpreet Singh', 'BAT', false, 30, 42, 'replay_2027', true, 'India', false, 20, 0.53, '{"matches":9,"recentMatches":0,"battingIndex":32.5,"runs":139,"strikeRate":120.9,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158122, 'Ankit Kumar', 'BAT', false, 30, 27, 'replay_2027', true, 'India', false, 20, 0.76, '{"matches":10,"recentMatches":10,"bowlingIndex":57.1,"recentFormIndex":10,"runs":1,"strikeRate":16.7,"wickets":17,"economy":10.95,"recentRuns":1,"recentWickets":17,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158126, 'Manan Vohra', 'BAT', false, 30, 47, 'replay_2027', true, 'India', false, 20, 0.88, '{"matches":56,"recentMatches":0,"battingIndex":48.5,"runs":1083,"strikeRate":130.6,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (217273, 'Aman Mokhade', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 20, 0, null),
  (217274, 'Jay Jain', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 20, 0, null),
  (217275, 'Paul Walter', 'BAT', true, 50, null, 'replay_2027', true, 'England', false, 20, 0, null),
  (217276, 'Rahul Kumar', 'BAT', false, 30, 24, 'replay_2027', true, 'India', false, 20, 0.93, '{"matches":104,"recentMatches":0,"battingIndex":14.2,"bowlingIndex":55,"runs":310,"strikeRate":113.1,"wickets":105,"economy":8.42,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100001, 'R S Ambrish', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 21, 0, null),
  (158200, 'Ayush Vartak', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 21, 0, null),
  (158279, 'Varun Bisht', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 21, 0, null),
  (158292, 'Tripuresh Singh', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 21, 0, null),
  (217277, 'Arjun Rajput', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 21, 0, null),
  (217278, 'Deepesh Devendran', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 21, 0, null),
  (217279, 'Kartik Yadav', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 21, 0, null),
  (217280, 'Mohit Ulva', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 21, 0, null),
  (158116, 'Tushar Raheja', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 22, 0, null),
  (158136, 'Abhishek Pathak', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 22, 0, null),
  (158169, 'Hardik Tamore', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 22, 0, null),
  (159818, 'Dinesh Bana', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 22, 0, null),
  (160081, 'Rituraj Sharma', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 22, 0, null),
  (217281, 'Aditya Raval', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 22, 0, null),
  (217282, 'Ashish Siwach', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 22, 0, null),
  (217283, 'Athish SR', 'WK', false, 30, null, 'replay_2027', true, 'India', false, 22, 0, null),
  (100112, 'Kuldip Yadav', 'BOWL', false, 30, 62, 'replay_2027', true, 'India', false, 23, 0.95, '{"matches":111,"recentMatches":27,"battingIndex":10,"bowlingIndex":57.6,"recentFormIndex":53.4,"runs":210,"strikeRate":83,"wickets":112,"economy":8.29,"recentRuns":27,"recentWickets":25,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158098, 'KM Asif', 'BOWL', false, 30, 48, 'replay_2027', true, 'India', false, 23, 0.47, '{"matches":7,"recentMatches":0,"bowlingIndex":36.7,"runs":0,"strikeRate":0,"wickets":7,"economy":10.42,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158170, 'Sayan Ghosh', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 23, 0, null),
  (217284, 'Jakeem Pollard', 'BOWL', true, 40, null, 'replay_2027', true, 'West Indies', false, 23, 0, null),
  (217285, 'Navpreet Singh', 'BOWL', false, 30, 57, 'replay_2027', true, 'India', false, 23, 0.2, '{"matches":2,"recentMatches":0,"bowlingIndex":78.8,"runs":0,"wickets":1,"economy":3.75,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (217286, 'Pranav Ragavendra', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 23, 0, null),
  (217287, 'Sahil Bhaskar', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 23, 0, null),
  (217288, 'Tom Balkin', 'BOWL', true, 30, null, 'replay_2027', true, 'Australia', false, 23, 0, null),
  (158210, 'Jikku Bright', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 24, 0, null),
  (159429, 'Ramesh Kumar', 'BOWL', false, 30, 62, 'replay_2027', true, 'India', false, 24, 0.93, '{"matches":104,"recentMatches":0,"battingIndex":14.2,"bowlingIndex":55,"runs":310,"strikeRate":113.1,"wickets":105,"economy":8.42,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (159940, 'Jassinder Singh', 'BOWL', false, 30, 47, 'replay_2027', true, 'India', false, 24, 0.5, '{"matches":8,"recentMatches":0,"bowlingIndex":34.8,"runs":8,"strikeRate":72.7,"wickets":6,"economy":10.06,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (160056, 'Tejpreet Singh', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 24, 0, null),
  (217289, 'Aniket Rahal', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 24, 0, null),
  (217290, 'Jishan Adil', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 24, 0, null),
  (217291, 'Khairullah Nikmal', 'BOWL', true, 30, null, 'replay_2027', true, 'Afghanistan', false, 24, 0, null),
  (217292, 'Mayur Patel', 'BOWL', false, 30, 74, 'replay_2027', true, 'India', false, 24, 0.89, '{"matches":63,"recentMatches":0,"battingIndex":10,"bowlingIndex":69.1,"runs":39,"strikeRate":95.1,"wickets":74,"economy":7.52,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100091, 'Zak Foulkes', 'AR', true, 100, null, 'replay_2027', true, 'New Zealand', true, 25, 0, null),
  (100253, 'Wanindu Hasaranga', 'AR', true, 200, null, 'replay_2027', true, 'Sri Lanka', true, 25, 0, null),
  (100256, 'George Linde', 'AR', true, 125, 48, 'replay_2027', true, 'South Africa', true, 25, 0.48, '{"matches":3,"recentMatches":3,"battingIndex":41.5,"bowlingIndex":26.2,"recentFormIndex":33.9,"runs":31,"strikeRate":147.6,"wickets":1,"economy":8.92,"recentRuns":31,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158082, 'Dunith Wellalage', 'AR', true, 100, null, 'replay_2027', true, 'Sri Lanka', true, 25, 0, null),
  (158093, 'Eathan Bosch', 'AR', true, 75, null, 'replay_2027', true, 'South Africa', true, 25, 0, null),
  (158094, 'Chris Green', 'AR', true, 75, null, 'replay_2027', true, 'Australia', true, 25, 0, null),
  (191582, 'Jason Smith', 'AR', true, 75, null, 'replay_2027', true, 'South Africa', true, 25, 0, null),
  (100031, 'Dushmantha Chameera', 'BOWL', true, 100, null, 'replay_2027', true, 'Sri Lanka', true, 26, 0, null),
  (100069, 'Kwena Maphaka', 'BOWL', true, 75, 37, 'replay_2027', true, 'South Africa', true, 26, 0.47, '{"matches":4,"recentMatches":2,"bowlingIndex":10,"recentFormIndex":15.3,"runs":8,"strikeRate":400,"wickets":2,"economy":13,"recentRuns":8,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158092, 'Billy Stanlake', 'BOWL', true, 125, 58, 'replay_2027', true, 'Australia', true, 26, 0.43, '{"matches":6,"recentMatches":0,"bowlingIndex":61.5,"runs":5,"strikeRate":250,"wickets":7,"economy":8.33,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (159931, 'Lizaad Williams', 'BOWL', true, 75, 44, 'replay_2027', true, 'South Africa', true, 26, 0.2, '{"matches":2,"recentMatches":0,"bowlingIndex":10,"runs":1,"strikeRate":50,"wickets":1,"economy":12,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (217293, 'Matthew Fisher', 'BOWL', true, 100, null, 'replay_2027', true, 'New Zealand', true, 26, 0, null),
  (100129, 'Danish Malewar', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 27, 0, '{"matches":2,"recentMatches":2,"runs":2,"strikeRate":40,"wickets":0,"recentRuns":2,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158104, 'Aarya Desai', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 27, 0, null),
  (158123, 'Rohan Kunnummal', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 27, 0, null),
  (158125, 'Salman Nizar', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 27, 0, null),
  (158155, 'Adarsh Singh', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 27, 0, null),
  (160085, 'Yajas Sharma', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 27, 0, null),
  (217294, 'Parth Choudhary', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 27, 0, null),
  (217295, 'Sachin Yadav', 'BAT', false, 30, 70, 'replay_2027', true, 'India', false, 27, 0.97, '{"matches":179,"recentMatches":29,"battingIndex":71.1,"recentFormIndex":89.8,"runs":4581,"strikeRate":148.5,"wickets":0,"economy":8,"recentRuns":987,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100238, 'Aman Bhadoriya', 'BAT', false, 30, null, 'replay_2027', true, 'India', true, 28, 0, null),
  (158220, 'Sunny Sandhu', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 28, 0, null),
  (158252, 'Pugazhendi Akash', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 28, 0, null),
  (158258, 'Aryaman Singh', 'AR', false, 30, 41, 'replay_2027', true, 'India', false, 28, 0.95, '{"matches":97,"recentMatches":32,"battingIndex":10,"bowlingIndex":53.9,"recentFormIndex":30.4,"runs":32,"strikeRate":68.1,"wickets":111,"economy":9.19,"recentRuns":3,"recentWickets":35,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158274, 'Ritik Tada', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 28, 0, null),
  (159775, 'Maxwell Swaminathan', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 28, 0, null),
  (160102, 'Arjun Azad', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 28, 0, null),
  (217296, 'Yash Kadam', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 28, 0, null),
  (158138, 'Vidwath Kaverappa', 'BOWL', false, 30, 55, 'replay_2027', true, 'India', false, 29, 0.11, '{"matches":1,"recentMatches":0,"bowlingIndex":85.5,"runs":0,"wickets":2,"economy":9,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158139, 'Vijay Kumar', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 29, 0, null),
  (158225, 'Atif Mushtaq', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 29, 0, null),
  (159975, 'Rakshan Readdi', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 29, 0, null),
  (160069, 'Anshuman Hooda', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 29, 0, null),
  (217297, 'Arbind Rai', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 29, 0, null),
  (217298, 'Ishant Bhardwaj', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 29, 0, null),
  (217299, 'JJ Basson', 'BOWL', true, 30, null, 'replay_2027', true, 'South Africa', false, 29, 0, null),
  (100205, 'Richard Gleeson', 'BOWL', true, 150, 46, 'replay_2027', true, 'England', true, 30, 0.36, '{"matches":3,"recentMatches":1,"bowlingIndex":31.1,"recentFormIndex":30.2,"runs":2,"strikeRate":100,"wickets":2,"economy":9.71,"recentRuns":0,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158077, 'Taskin Ahmed', 'BOWL', true, 75, null, 'replay_2027', true, 'Bangladesh', true, 30, 0, null),
  (158084, 'Matthew Potts', 'BOWL', true, 75, null, 'replay_2027', true, 'England', true, 30, 0, null),
  (158085, 'Nahid Rana', 'BOWL', true, 200, 26, 'replay_2027', true, 'Bangladesh', true, 30, 0.95, '{"matches":127,"recentMatches":20,"battingIndex":60,"bowlingIndex":26.6,"recentFormIndex":10,"runs":3078,"strikeRate":137.7,"wickets":10,"economy":9.03,"recentRuns":442,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (159507, 'Reece Topley', 'BOWL', true, 75, 38, 'replay_2027', true, 'England', true, 30, 0.48, '{"matches":6,"recentMatches":1,"bowlingIndex":24.6,"recentFormIndex":10,"runs":3,"strikeRate":50,"wickets":5,"economy":11.1,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (159548, 'Jayden Seales', 'BOWL', true, 150, null, 'replay_2027', true, 'West Indies', true, 30, 0, null),
  (159566, 'Blair Tickner', 'BOWL', true, 100, null, 'replay_2027', true, 'New Zealand', true, 30, 0, null),
  (160030, 'Hasan Mahmud', 'BOWL', true, 75, null, 'replay_2027', true, 'Bangladesh', true, 30, 0, null),
  (158263, 'Anirudh Singh', 'BAT', false, 30, 40, 'replay_2027', true, 'India', false, 31, 0.38, '{"matches":5,"recentMatches":0,"battingIndex":16.5,"runs":63,"strikeRate":95.5,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158289, 'Rahul Raj Namala', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 31, 0, null),
  (160057, 'Musaif Ajaz', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 31, 0, null),
  (217300, 'Anmol Sharma', 'BAT', false, 30, 36, 'replay_2027', true, 'India', false, 31, 0.73, '{"matches":22,"recentMatches":0,"battingIndex":27.3,"bowlingIndex":48.9,"runs":87,"strikeRate":129.9,"wickets":12,"economy":7.36,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (217301, 'Matthew de Villiers', 'BAT', true, 30, null, 'replay_2027', true, 'South Africa', false, 31, 0, null),
  (100114, 'Atharva Ankolekar', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 32, 0, null),
  (100149, 'Daksh Kamra', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 32, 0, null),
  (100219, 'Swapnil Singh', 'BAT', false, 30, 31, 'replay_2027', true, 'India', false, 32, 0.64, '{"matches":14,"recentMatches":0,"battingIndex":11.5,"bowlingIndex":32.2,"runs":51,"strikeRate":113.3,"wickets":7,"economy":8.93,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158114, 'Eden Apple Tom', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 32, 0, null),
  (158129, 'Sairaj Patil', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 32, 0, null),
  (159749, 'Dev Lakra', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 32, 0, null),
  (159812, 'Jordan Thompson', 'AR', true, 50, null, 'replay_2027', true, 'England', false, 32, 0, null),
  (217302, 'Madhav Singh Pathania', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 32, 0, null),
  (158265, 'Lalit Yadav', 'BOWL', false, 30, 44, 'replay_2027', true, 'India', false, 33, 0.77, '{"matches":27,"recentMatches":0,"battingIndex":20.8,"bowlingIndex":33.8,"runs":305,"strikeRate":105.2,"wickets":10,"economy":8.85,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (159978, 'Manit Jasrotia', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 33, 0, null),
  (217303, 'Divansh Rawat', 'BOWL', false, 50, null, 'replay_2027', true, 'India', false, 33, 0, null),
  (217304, 'Ganesh Suthar', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 33, 0, null),
  (217305, 'Jitender Rana', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 33, 0, null),
  (217306, 'Parush Mandal', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 33, 0, null),
  (158109, 'Abhinav Tejrana', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 34, 0, null),
  (158152, 'Dheeraj Kumar', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 34, 0, null),
  (159815, 'Shubham Khajuria', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 34, 0, null),
  (159914, 'Swastik Chhikara', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 34, 0, null),
  (160072, 'Joshua Brown', 'BAT', true, 40, null, 'replay_2027', true, 'Australia', false, 34, 0, null),
  (217307, 'S Sooraj Varma', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 34, 0, null),
  (217308, 'Sumeir Zaveri', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 34, 0, null),
  (217309, 'Yash Bhatia', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 34, 0, null),
  (100100, 'Aman Khan', 'BAT', false, 30, 35, 'replay_2027', true, 'India', false, 35, 0.6, '{"matches":12,"recentMatches":0,"battingIndex":19.4,"runs":115,"strikeRate":110.6,"wickets":0,"economy":13,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100133, 'Mayank Rawat', 'BAT', false, 30, null, 'replay_2027', true, 'India', false, 35, 0, '{"matches":1,"recentMatches":1,"runs":0,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100179, 'Praveen Dubey', 'BAT', false, 30, 42, 'replay_2027', true, 'India', false, 35, 0.45, '{"matches":5,"recentMatches":1,"battingIndex":10,"bowlingIndex":32.1,"recentFormIndex":40.5,"runs":23,"strikeRate":69.7,"wickets":2,"economy":8.54,"recentRuns":0,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158110, 'Tanush Kotian', 'AR', false, 30, 47, 'replay_2027', true, 'India', false, 35, 0.11, '{"matches":1,"recentMatches":0,"battingIndex":18.4,"runs":24,"strikeRate":77.4,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158127, 'Yuvraj Chaudhary', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 35, 0, null),
  (158161, 'Atit Sheth', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 35, 0, null),
  (159444, 'Hrithik Shokeen', 'AR', false, 30, 35, 'replay_2027', true, 'India', false, 35, 0.62, '{"matches":13,"recentMatches":0,"battingIndex":16.3,"bowlingIndex":25.2,"runs":66,"strikeRate":101.5,"wickets":5,"economy":9.24,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (217310, 'Chiragvir Dhindsa', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 35, 0, null),
  (100163, 'Navdeep Saini', 'BOWL', false, 50, 34, 'replay_2027', true, 'India', false, 36, 0.82, '{"matches":33,"recentMatches":2,"battingIndex":10,"bowlingIndex":42.3,"recentFormIndex":10,"runs":33,"strikeRate":89.2,"wickets":24,"economy":8.8,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158173, 'Sunil Kumar', 'BOWL', false, 30, 40, 'replay_2027', true, 'India', false, 36, 0.33, '{"matches":4,"recentMatches":0,"battingIndex":10,"bowlingIndex":10,"runs":18,"strikeRate":75,"wickets":0,"economy":11.4,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158177, 'Irfan Umair', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 36, 0, null),
  (158202, 'Sayed Irfan Aftab', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 36, 0, null),
  (191571, 'Ajay Yadav', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 36, 0, '{"matches":8,"recentMatches":0,"battingIndex":23.6,"runs":49,"strikeRate":125.6,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (217311, 'Gideon Peters', 'BOWL', true, 30, null, 'replay_2027', true, 'South Africa', false, 36, 0, null),
  (217312, 'Harsh Tanna', 'BOWL', false, 30, null, 'replay_2027', true, 'India', false, 36, 0, null),
  (158218, 'R Rajkumar', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 37, 0, null),
  (158234, 'Shubhang Hegde', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 37, 0, null),
  (158268, 'Sammar Gajjar', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 37, 0, null),
  (159901, 'Rajandeep Singh', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 37, 0, null),
  (159909, 'Divyansh Joshi', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 37, 0, null),
  (160108, 'Yash Dabas', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 37, 0, null),
  (217313, 'Kartik Siddhu', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 37, 0, null),
  (217314, 'Vanshaj Sharma', 'AR', false, 30, 57, 'replay_2027', true, 'India', false, 37, 0.27, '{"matches":3,"recentMatches":0,"battingIndex":100,"bowlingIndex":10,"runs":69,"strikeRate":146.8,"wickets":0,"economy":12.33,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158131, 'Harsh Tyagi', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 38, 0, null),
  (158275, 'Luckyraj Vaghela', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 38, 0, null),
  (191613, 'Yash Rathod', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 38, 0, null),
  (217315, 'Amshi de Silva', 'AR', true, 40, null, 'replay_2027', true, 'USA', false, 38, 0, null),
  (217316, 'Aryan Pandey', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 38, 0, null),
  (217317, 'Ashwanth Valthapa', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 38, 0, null),
  (217318, 'Mopada Ravikiran', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 38, 0, null),
  (217319, 'Rohit Kumar', 'AR', false, 30, 46, 'replay_2027', true, 'India', false, 38, 0.93, '{"matches":104,"recentMatches":0,"battingIndex":14.2,"bowlingIndex":55,"runs":310,"strikeRate":113.1,"wickets":105,"economy":8.42,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158199, 'Utkarsh Singh', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 39, 0, null),
  (158273, 'Ajay Kookana', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 39, 0, null),
  (159761, 'Jitender Pal', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 39, 0, null),
  (159762, 'Jonty Sidhu', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 39, 0, null),
  (159781, 'Rohan Rana', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 39, 0, null),
  (217320, 'Ankit Dabas', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 39, 0, null),
  (217321, 'Irfan ul-Haq', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 39, 0, null),
  (217322, 'Pavan Shankar', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 39, 0, null),
  (217323, 'Siddhant Bansal', 'AR', false, 30, null, 'replay_2027', true, 'India', false, 39, 0, null),
  (217324, 'Sumit Sharma', 'AR', false, 30, 51, 'replay_2027', true, 'India', false, 39, 0.91, '{"matches":39,"recentMatches":26,"bowlingIndex":39.4,"recentFormIndex":37,"runs":0,"wickets":27,"economy":8.89,"recentRuns":0,"recentWickets":17,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (100050, 'Pathum Nissanka', 'BAT', true, 75, 63, 'replay_2027', true, 'Sri Lanka', true, 40, 0.76, '{"matches":10,"recentMatches":10,"battingIndex":77.6,"recentFormIndex":77.6,"runs":278,"strikeRate":158.9,"wickets":0,"recentRuns":278,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158032, 'Daryl Mitchell', 'BAT', true, 200, 49, 'replay_2027', true, 'New Zealand', true, 40, 0.65, '{"matches":15,"recentMatches":0,"battingIndex":52.6,"bowlingIndex":10,"runs":351,"strikeRate":131.5,"wickets":1,"economy":12.13,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (158069, 'Tim Robinson', 'BAT', true, 75, null, 'replay_2027', true, 'New Zealand', true, 40, 0, null),
  (158076, 'Bevon Jacobs', 'BAT', true, 200, null, 'replay_2027', true, 'New Zealand', true, 40, 0, null),
  (159894, 'Jordan Hermann', 'BAT', true, 75, null, 'replay_2027', true, 'South Africa', true, 40, 0, null),
  (217349, 'Shamim Hossain', 'BAT', true, 75, null, 'replay_2027', true, 'Bangladesh', true, 40, 0, null),
  (217351, 'Pavan Rathnayake', 'BAT', true, 75, null, 'replay_2027', true, 'Sri Lanka', true, 40, 0, null),
  (217352, 'Tawhid Hridoy', 'BAT', true, 75, null, 'replay_2027', true, 'Sri Lanka', true, 40, 0, null)
on conflict (id) do update set
  name = excluded.name,
  role = excluded.role,
  overseas = excluded.overseas,
  base_price = excluded.base_price,
  rating = excluded.rating,
  pool_type = excluded.pool_type,
  verified = excluded.verified,
  nationality = excluded.nationality,
  capped = excluded.capped,
  set_number = excluded.set_number,
  confidence = excluded.confidence,
  stats = excluded.stats;

-- ============================================================================
-- 3. UPSERT ALL 181 OFFICIAL RETAINED / TRADED IPL 2027 PLAYERS
-- ============================================================================
insert into public.players (id, name, role, overseas, base_price, rating, pool_type, verified, nationality, capped, set_number, confidence, stats)
values
  (200092, 'Ruturaj Gaikwad', 'BAT', false, 1800, 54, 'ipl2027_retained', true, 'India', true, null, 0.93, '{"matches":85,"recentMatches":19,"battingIndex":72.4,"recentFormIndex":52.6,"runs":2839,"strikeRate":135.6,"wickets":0,"recentRuns":459,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200108, 'Sanju Samson', 'WK', false, 1800, 57, 'ipl2027_retained', true, 'India', true, null, 0.97, '{"matches":190,"recentMatches":23,"battingIndex":66.4,"recentFormIndex":84,"runs":5181,"strikeRate":141.1,"wickets":0,"recentRuns":762,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200109, 'Kartik Sharma', 'BAT', false, 1420, 54, 'ipl2027_retained', true, 'India', false, null, 0.77, '{"matches":11,"recentMatches":11,"battingIndex":61.5,"recentFormIndex":61.5,"runs":295,"strikeRate":136.6,"wickets":0,"recentRuns":295,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200088, 'Shivam Dube', 'AR', false, 1200, 48, 'ipl2027_retained', true, 'India', true, null, 0.94, '{"matches":92,"recentMatches":27,"battingIndex":63.4,"bowlingIndex":10,"recentFormIndex":35.5,"runs":2129,"strikeRate":145.4,"wickets":6,"economy":10.79,"recentRuns":627,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200104, 'Noor Ahmad', 'BOWL', true, 1000, 72, 'ipl2027_retained', true, 'Afghanistan', true, null, 0.92, '{"matches":51,"recentMatches":28,"battingIndex":10,"bowlingIndex":64,"recentFormIndex":67.6,"runs":31,"strikeRate":53.4,"wickets":61,"economy":8.17,"recentRuns":18,"recentWickets":37,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200085, 'Rahul Chahar', 'BOWL', false, 520, 37, 'ipl2027_retained', true, 'India', true, null, 0.91, '{"matches":80,"recentMatches":2,"battingIndex":10,"bowlingIndex":58.7,"recentFormIndex":10,"runs":129,"strikeRate":104,"wickets":75,"economy":7.78,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200099, 'Anshul Kamboj', 'BOWL', false, 340, 59, 'ipl2027_retained', true, 'India', true, null, 0.88, '{"matches":25,"recentMatches":22,"battingIndex":33.2,"bowlingIndex":49.4,"recentFormIndex":54,"runs":74,"strikeRate":142.3,"wickets":31,"economy":9.97,"recentRuns":72,"recentWickets":29,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200009, 'Jack Edwards', 'AR', true, 300, null, 'ipl2027_retained', true, 'Australia', true, null, 0, null),
  (200084, 'Dewald Brevis', 'BAT', true, 220, 60, 'ipl2027_retained', true, 'South Africa', true, null, 0.87, '{"matches":27,"recentMatches":17,"battingIndex":65.1,"recentFormIndex":73.4,"runs":606,"strikeRate":146,"wickets":1,"economy":16,"recentRuns":376,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200095, 'Gurjapneet Singh', 'BOWL', false, 220, 42, 'ipl2027_retained', true, 'India', false, null, 0.71, '{"matches":8,"recentMatches":8,"bowlingIndex":29.2,"recentFormIndex":29.2,"runs":0,"wickets":4,"economy":9.26,"recentRuns":0,"recentWickets":4,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200097, 'Akeal Hosein', 'BOWL', true, 200, 64, 'ipl2027_retained', true, 'West Indies', true, null, 0.7, '{"matches":8,"recentMatches":7,"battingIndex":45.1,"bowlingIndex":60.3,"recentFormIndex":63.4,"runs":21,"strikeRate":161.5,"wickets":9,"economy":8.3,"recentRuns":5,"recentWickets":8,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200106, 'Jamie Overton', 'AR', true, 150, 72, 'ipl2027_retained', true, 'England', true, null, 0.8, '{"matches":13,"recentMatches":13,"battingIndex":65.2,"bowlingIndex":45.4,"recentFormIndex":55.3,"runs":151,"strikeRate":162.4,"wickets":14,"economy":9.76,"recentRuns":151,"recentWickets":14,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200101, 'Sarfaraz Khan', 'BAT', false, 75, 58, 'ipl2027_retained', true, 'India', true, null, 0.9, '{"matches":58,"recentMatches":8,"battingIndex":46.4,"recentFormIndex":76.6,"runs":746,"strikeRate":137.4,"wickets":0,"economy":18,"recentRuns":161,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200103, 'Ayush Mhatre', 'BAT', false, 30, 76, 'ipl2027_retained', true, 'India', false, null, 0.8, '{"matches":13,"recentMatches":13,"battingIndex":100,"recentFormIndex":100,"runs":441,"strikeRate":183.8,"wickets":0,"recentRuns":441,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200086, 'Mukesh Choudhary', 'BOWL', false, 30, 52, 'ipl2027_retained', true, 'India', false, null, 0.83, '{"matches":24,"recentMatches":10,"bowlingIndex":45.8,"recentFormIndex":42.2,"runs":8,"strikeRate":100,"wickets":25,"economy":9.58,"recentRuns":2,"recentWickets":9,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200093, 'Ramakrishna Ghosh', 'BAT', false, 30, 51, 'ipl2027_retained', true, 'India', false, null, 0.24, '{"matches":1,"recentMatches":1,"bowlingIndex":58.5,"recentFormIndex":58.5,"runs":0,"wickets":1,"economy":8,"recentRuns":0,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200094, 'Shreyas Gopal', 'AR', false, 30, 47, 'ipl2027_retained', true, 'India', false, null, 0.87, '{"matches":52,"recentMatches":0,"battingIndex":11.2,"bowlingIndex":57.7,"runs":180,"strikeRate":106.5,"wickets":52,"economy":8.17,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200107, 'Urvil Patel', 'WK', false, 30, 64, 'ipl2027_retained', true, 'India', false, null, 0.76, '{"matches":10,"recentMatches":10,"battingIndex":94.4,"recentFormIndex":94.4,"runs":197,"strikeRate":205.2,"wickets":0,"recentRuns":197,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200043, 'Axar Patel', 'AR', false, 1650, 67, 'ipl2027_retained', true, 'India', true, null, 0.96, '{"matches":177,"recentMatches":27,"battingIndex":41.2,"bowlingIndex":56.6,"recentFormIndex":48.9,"runs":2089,"strikeRate":133.7,"wickets":139,"economy":7.43,"recentRuns":436,"recentWickets":16,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200261, 'Rishabh Pant', 'WK', false, 1500, 46, 'ipl2027_retained', true, 'India', true, null, 0.96, '{"matches":139,"recentMatches":28,"battingIndex":70.9,"recentFormIndex":53.6,"runs":3879,"strikeRate":146.7,"wickets":0,"recentRuns":582,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200045, 'KL Rahul', 'BAT', false, 1400, 77, 'ipl2027_retained', true, 'India', true, null, 0.96, '{"matches":160,"recentMatches":28,"battingIndex":83.5,"recentFormIndex":100,"runs":5828,"strikeRate":139.2,"wickets":0,"recentRuns":1139,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200052, 'Tristan Stubbs', 'BAT', true, 1000, 53, 'ipl2027_retained', true, 'South Africa', true, null, 0.92, '{"matches":47,"recentMatches":29,"battingIndex":65.1,"bowlingIndex":19.8,"recentFormIndex":56.2,"runs":986,"strikeRate":151.9,"wickets":4,"economy":11.5,"recentRuns":581,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200037, 'Auqib Nabi', 'BOWL', false, 840, 31, 'ipl2027_retained', true, 'India', true, null, 0.61, '{"matches":5,"recentMatches":5,"bowlingIndex":10,"recentFormIndex":10,"runs":14,"strikeRate":350,"wickets":0,"economy":11.46,"recentRuns":14,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200034, 'Mukesh Kumar', 'BOWL', false, 800, 40, 'ipl2027_retained', true, 'India', true, null, 0.9, '{"matches":42,"recentMatches":22,"battingIndex":10,"bowlingIndex":35.1,"recentFormIndex":27.3,"runs":10,"strikeRate":55.6,"wickets":42,"economy":10.59,"recentRuns":0,"recentWickets":18,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200048, 'Ashutosh Sharma', 'BAT', false, 380, 63, 'ipl2027_retained', true, 'India', false, null, 0.89, '{"matches":32,"recentMatches":21,"battingIndex":74.1,"recentFormIndex":75.2,"runs":564,"strikeRate":168.9,"wickets":0,"recentRuns":375,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200036, 'David Miller', 'BAT', true, 200, 49, 'ipl2027_retained', true, 'South Africa', true, null, 0.96, '{"matches":152,"recentMatches":22,"battingIndex":57.1,"recentFormIndex":50.6,"runs":3288,"strikeRate":139.4,"wickets":0,"recentRuns":364,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200033, 'Kyle Jamieson', 'BOWL', true, 200, 49, 'ipl2027_retained', true, 'New Zealand', true, null, 0.75, '{"matches":15,"recentMatches":6,"battingIndex":10,"bowlingIndex":41.8,"recentFormIndex":39.5,"runs":77,"strikeRate":105.5,"wickets":16,"economy":10.12,"recentRuns":12,"recentWickets":7,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200040, 'Lungi Ngidi', 'BOWL', true, 200, 72, 'ipl2027_retained', true, 'South Africa', true, null, 0.86, '{"matches":28,"recentMatches":14,"bowlingIndex":74.8,"recentFormIndex":64.8,"runs":4,"strikeRate":44.4,"wickets":42,"economy":8.41,"recentRuns":4,"recentWickets":17,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200047, 'Sameer Rizvi', 'BAT', false, 95, 59, 'ipl2027_retained', true, 'India', false, null, 0.86, '{"matches":25,"recentMatches":17,"battingIndex":61.4,"recentFormIndex":72.8,"runs":424,"strikeRate":144.7,"wickets":0,"recentRuns":373,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200049, 'Prithvi Shaw', 'BAT', false, 75, 56, 'ipl2027_retained', true, 'India', true, null, 0.91, '{"matches":79,"recentMatches":0,"battingIndex":63.9,"runs":1892,"strikeRate":147.5,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200041, 'Vipraj Nigam', 'BOWL', false, 50, 43, 'ipl2027_retained', true, 'India', false, null, 0.86, '{"matches":19,"recentMatches":19,"battingIndex":69.1,"bowlingIndex":32.6,"recentFormIndex":32.6,"runs":157,"strikeRate":176.4,"wickets":13,"economy":9.77,"recentRuns":157,"recentWickets":13,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200053, 'Madhav Tiwari', 'BAT', false, 40, 52, 'ipl2027_retained', true, 'India', false, null, 0.61, '{"matches":5,"recentMatches":5,"battingIndex":59.6,"bowlingIndex":47.9,"recentFormIndex":59.6,"runs":21,"strikeRate":175,"wickets":4,"economy":9.18,"recentRuns":21,"recentWickets":4,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200002, 'Zeeshan Ansari', 'BOWL', false, 40, 40, 'ipl2027_retained', true, 'India', false, null, 0.76, '{"matches":10,"recentMatches":10,"bowlingIndex":27.5,"recentFormIndex":27.5,"runs":0,"wickets":6,"economy":9.84,"recentRuns":0,"recentWickets":6,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200054, 'Tripurana Vijay', 'BOWL', false, 30, 43, 'ipl2027_retained', true, 'India', false, null, 0.24, '{"matches":1,"recentMatches":1,"bowlingIndex":10,"recentFormIndex":10,"runs":0,"wickets":0,"economy":14.5,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200235, 'Rashid Khan', 'BOWL', true, 1800, 62, 'ipl2027_retained', true, 'Afghanistan', true, null, 0.96, '{"matches":153,"recentMatches":32,"battingIndex":44.7,"bowlingIndex":71.1,"recentFormIndex":45.4,"runs":635,"strikeRate":156.4,"wickets":179,"economy":7.28,"recentRuns":90,"recentWickets":30,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200227, 'Shubman Gill', 'BAT', false, 1650, 76, 'ipl2027_retained', true, 'India', true, null, 0.96, '{"matches":134,"recentMatches":31,"battingIndex":79.2,"recentFormIndex":100,"runs":4598,"strikeRate":142.1,"wickets":0,"recentRuns":1382,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200225, 'Jos Buttler', 'WK', true, 1575, 63, 'ipl2027_retained', true, 'England', true, null, 0.96, '{"matches":138,"recentMatches":31,"battingIndex":82.2,"recentFormIndex":89.5,"runs":4647,"strikeRate":149.7,"wickets":0,"recentRuns":1064,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200243, 'Mohammed Siraj', 'BOWL', false, 1225, 59, 'ipl2027_retained', true, 'India', true, null, 0.96, '{"matches":125,"recentMatches":32,"battingIndex":10,"bowlingIndex":52.3,"recentFormIndex":51.5,"runs":117,"strikeRate":84.2,"wickets":128,"economy":8.78,"recentRuns":8,"recentWickets":35,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200234, 'Kagiso Rabada', 'BOWL', true, 1075, 68, 'ipl2027_retained', true, 'South Africa', true, null, 0.94, '{"matches":101,"recentMatches":21,"battingIndex":12.5,"bowlingIndex":69.2,"recentFormIndex":57.5,"runs":262,"strikeRate":109.6,"wickets":151,"economy":8.79,"recentRuns":56,"recentWickets":31,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200230, 'Prasidh Krishna', 'BOWL', false, 950, null, 'ipl2027_retained', true, 'India', true, null, 0, null),
  (200238, 'Sai Sudharsan', 'BAT', false, 850, null, 'ipl2027_retained', true, 'India', true, null, 0, null),
  (200228, 'Jason Holder', 'AR', true, 700, 67, 'ipl2027_retained', true, 'West Indies', true, null, 0.9, '{"matches":57,"recentMatches":11,"battingIndex":24.3,"bowlingIndex":61.5,"recentFormIndex":53.6,"runs":324,"strikeRate":123.2,"wickets":70,"economy":8.58,"recentRuns":65,"recentWickets":17,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200022, 'Harshal Patel', 'BOWL', false, 400, 52, 'ipl2027_retained', true, 'India', true, null, 0.95, '{"matches":123,"recentMatches":18,"battingIndex":15.5,"bowlingIndex":59.1,"recentFormIndex":36,"runs":280,"strikeRate":117.6,"wickets":151,"economy":8.92,"recentRuns":31,"recentWickets":16,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200245, 'Rahul Tewatia', 'BAT', false, 400, 43, 'ipl2027_retained', true, 'India', false, null, 0.96, '{"matches":124,"recentMatches":31,"battingIndex":41.9,"bowlingIndex":45.5,"recentFormIndex":45.2,"runs":1302,"strikeRate":138.1,"wickets":32,"economy":7.91,"recentRuns":289,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200246, 'Washington Sundar', 'AR', false, 320, 58, 'ipl2027_retained', true, 'India', true, null, 0.94, '{"matches":83,"recentMatches":23,"battingIndex":41.3,"bowlingIndex":45.8,"recentFormIndex":43.1,"runs":888,"strikeRate":135.4,"wickets":40,"economy":7.77,"recentRuns":510,"recentWickets":3,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200232, 'Glenn Phillips', 'BAT', true, 200, 37, 'ipl2027_retained', true, 'New Zealand', true, null, 0.74, '{"matches":14,"recentMatches":6,"battingIndex":24,"bowlingIndex":40.5,"recentFormIndex":31.3,"runs":132,"strikeRate":121.1,"wickets":2,"economy":8,"recentRuns":67,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200237, 'Sai Kishore', 'BOWL', false, 200, null, 'ipl2027_retained', true, 'India', false, null, 0, null),
  (200223, 'Tom Banton', 'BAT', true, 200, 44, 'ipl2027_retained', true, 'England', true, null, 0.2, '{"matches":2,"recentMatches":0,"battingIndex":10,"runs":18,"strikeRate":90,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200222, 'Arshad Khan', 'BOWL', false, 130, 39, 'ipl2027_retained', true, 'India', false, null, 0.87, '{"matches":26,"recentMatches":17,"battingIndex":45.2,"bowlingIndex":22.3,"recentFormIndex":32,"runs":142,"strikeRate":149.5,"wickets":18,"economy":11.03,"recentRuns":46,"recentWickets":12,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200189, 'Suryansh Shedge', 'BAT', false, 100, 54, 'ipl2027_retained', true, 'India', true, null, 0.79, '{"matches":12,"recentMatches":12,"battingIndex":61.9,"bowlingIndex":10,"recentFormIndex":61.9,"runs":165,"strikeRate":163.4,"wickets":0,"economy":13.33,"recentRuns":165,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200240, 'Ashok Sharma', 'BOWL', false, 90, 45, 'ipl2027_retained', true, 'India', true, null, 0.65, '{"matches":6,"recentMatches":6,"bowlingIndex":32.8,"recentFormIndex":32.8,"runs":1,"strikeRate":25,"wickets":6,"economy":10.86,"recentRuns":1,"recentWickets":6,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200248, 'Jayant Yadav', 'AR', false, 75, 45, 'ipl2027_retained', true, 'India', true, null, 0.71, '{"matches":20,"recentMatches":0,"battingIndex":17.2,"bowlingIndex":47.3,"runs":40,"strikeRate":111.1,"wickets":8,"economy":6.85,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200231, 'Kumar Kushagra', 'WK', false, 65, 40, 'ipl2027_retained', true, 'India', false, null, 0.45, '{"matches":5,"recentMatches":1,"battingIndex":10,"recentFormIndex":41.8,"runs":21,"strikeRate":100,"wickets":0,"recentRuns":18,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200236, 'Anuj Rawat', 'WK', false, 30, 33, 'ipl2027_retained', true, 'India', false, null, 0.75, '{"matches":24,"recentMatches":0,"battingIndex":30.9,"runs":318,"strikeRate":119.1,"wickets":0,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200244, 'Manav Suthar', 'BOWL', false, 30, 35, 'ipl2027_retained', true, 'India', true, null, 0.58, '{"matches":5,"recentMatches":4,"bowlingIndex":10,"recentFormIndex":16.5,"runs":1,"strikeRate":50,"wickets":2,"economy":11.75,"recentRuns":0,"recentWickets":2,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200242, 'Nishant Sindhu', 'BAT', false, 30, 39, 'ipl2027_retained', true, 'India', false, null, 0.71, '{"matches":8,"recentMatches":8,"battingIndex":31.2,"recentFormIndex":31.2,"runs":63,"strikeRate":126,"wickets":0,"recentRuns":63,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200148, 'Cameron Green', 'AR', true, 2520, null, 'ipl2027_retained', true, 'Australia', true, null, 0, null),
  (200165, 'Rinku Singh', 'BAT', false, 1300, null, 'ipl2027_retained', true, 'India', true, null, 0, null),
  (200152, 'Sunil Narine', 'BOWL', true, 1200, 78, 'ipl2027_retained', true, 'West Indies', true, null, 0.97, '{"matches":201,"recentMatches":25,"battingIndex":60.6,"bowlingIndex":71,"recentFormIndex":71.8,"runs":1820,"strikeRate":165.3,"wickets":209,"economy":6.79,"recentRuns":286,"recentWickets":29,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200144, 'Varun Chakaravarthy', 'BOWL', false, 1200, null, 'ipl2027_retained', true, 'India', true, null, 0, null),
  (200159, 'Harshit Rana', 'BOWL', false, 400, 55, 'ipl2027_retained', true, 'India', true, null, 0.87, '{"matches":33,"recentMatches":13,"battingIndex":10,"bowlingIndex":53.9,"recentFormIndex":44.4,"runs":59,"strikeRate":105.4,"wickets":40,"economy":9.51,"recentRuns":57,"recentWickets":15,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200158, 'Ramandeep Singh', 'BAT', false, 400, 36, 'ipl2027_retained', true, 'India', true, null, 0.89, '{"matches":38,"recentMatches":19,"battingIndex":42.3,"bowlingIndex":45.9,"recentFormIndex":26.3,"runs":299,"strikeRate":145.9,"wickets":7,"economy":10.07,"recentRuns":129,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200156, 'Angkrish Raghuvanshi', 'BAT', false, 300, 62, 'ipl2027_retained', true, 'India', false, null, 0.9, '{"matches":35,"recentMatches":25,"battingIndex":71.8,"recentFormIndex":73.6,"runs":885,"strikeRate":145.6,"wickets":0,"recentRuns":722,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200142, 'Finn Allen', 'BAT', true, 200, null, 'ipl2027_retained', true, 'New Zealand', true, null, 0, null),
  (200143, 'Vaibhav Arora', 'BOWL', false, 180, 56, 'ipl2027_retained', true, 'India', false, null, 0.91, '{"matches":43,"recentMatches":23,"battingIndex":10,"bowlingIndex":47.1,"recentFormIndex":48.6,"runs":10,"strikeRate":37,"wickets":47,"economy":9.74,"recentRuns":1,"recentWickets":28,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200155, 'Rovman Powell', 'BAT', true, 150, 50, 'ipl2027_retained', true, 'West Indies', true, null, 0.88, '{"matches":39,"recentMatches":13,"battingIndex":51.5,"bowlingIndex":10,"recentFormIndex":55.5,"runs":555,"strikeRate":142.3,"wickets":1,"economy":11.67,"recentRuns":195,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200164, 'Tim Seifert', 'WK', true, 150, 30, 'ipl2027_retained', true, 'New Zealand', true, null, 0.57, '{"matches":6,"recentMatches":3,"battingIndex":12.2,"recentFormIndex":10,"runs":45,"strikeRate":109.8,"wickets":0,"recentRuns":19,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200153, 'Manish Pandey', 'BAT', false, 75, 58, 'ipl2027_retained', true, 'India', true, null, 0.96, '{"matches":180,"recentMatches":9,"battingIndex":48.5,"recentFormIndex":74.3,"runs":4021,"strikeRate":122,"wickets":0,"recentRuns":162,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200162, 'Anukul Roy', 'AR', false, 40, 41, 'ipl2027_retained', true, 'India', false, null, 0.86, '{"matches":25,"recentMatches":15,"battingIndex":16.9,"bowlingIndex":39,"recentFormIndex":31.4,"runs":78,"strikeRate":121.9,"wickets":15,"economy":8.9,"recentRuns":52,"recentWickets":10,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200169, 'Kartik Tyagi', 'BOWL', false, 30, 58, 'ipl2027_retained', true, 'India', false, null, 0.87, '{"matches":34,"recentMatches":14,"battingIndex":10,"bowlingIndex":40.7,"recentFormIndex":56.5,"runs":24,"strikeRate":92.3,"wickets":33,"economy":9.98,"recentRuns":11,"recentWickets":18,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200167, 'Prashant Solanki', 'BOWL', false, 30, 56, 'ipl2027_retained', true, 'India', false, null, 0.2, '{"matches":2,"recentMatches":0,"bowlingIndex":73.5,"runs":0,"wickets":2,"economy":6.33,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200160, 'Sarthak Ranjan', 'BAT', false, 30, null, 'ipl2027_retained', true, 'India', false, null, 0, null),
  (200147, 'Saurabh Dubey', 'BOWL', false, 30, null, 'ipl2027_retained', true, 'India', false, null, 0, null),
  (200262, 'Nicholas Pooran', 'WK', true, 2100, 59, 'ipl2027_retained', true, 'West Indies', true, null, 0.95, '{"matches":104,"recentMatches":28,"battingIndex":76.6,"recentFormIndex":82.4,"runs":2527,"strikeRate":163.8,"wickets":0,"recentRuns":758,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200055, 'Kuldeep Yadav', 'BOWL', false, 1325, 62, 'ipl2027_retained', true, 'India', true, null, 0.95, '{"matches":111,"recentMatches":27,"battingIndex":10,"bowlingIndex":57.6,"recentFormIndex":53.4,"runs":210,"strikeRate":83,"wickets":112,"economy":8.29,"recentRuns":27,"recentWickets":25,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200273, 'Mayank Yadav', 'BOWL', false, 1100, 35, 'ipl2027_retained', true, 'India', true, null, 0.7, '{"matches":10,"recentMatches":6,"bowlingIndex":35.6,"recentFormIndex":10,"runs":5,"strikeRate":100,"wickets":9,"economy":10.15,"recentRuns":5,"recentWickets":2,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200254, 'Josh Inglis', 'WK', true, 860, 67, 'ipl2027_retained', true, 'Australia', true, null, 0.84, '{"matches":17,"recentMatches":17,"battingIndex":97.2,"recentFormIndex":97.2,"runs":544,"strikeRate":173.2,"wickets":0,"recentRuns":544,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200265, 'Abdul Samad', 'BAT', false, 420, 49, 'ipl2027_retained', true, 'India', false, null, 0.93, '{"matches":71,"recentMatches":21,"battingIndex":49.5,"bowlingIndex":10,"recentFormIndex":53.4,"runs":859,"strikeRate":148.6,"wickets":2,"economy":13.16,"recentRuns":280,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200250, 'Ayush Badoni', 'BAT', false, 400, 56, 'ipl2027_retained', true, 'India', false, null, 0.93, '{"matches":66,"recentMatches":24,"battingIndex":54.8,"bowlingIndex":29.5,"recentFormIndex":68.7,"runs":1178,"strikeRate":140.9,"wickets":4,"economy":9.22,"recentRuns":544,"recentWickets":2,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200259, 'Mohsin Khan', 'BOWL', false, 400, 76, 'ipl2027_retained', true, 'India', false, null, 0.84, '{"matches":31,"recentMatches":7,"battingIndex":10,"bowlingIndex":64.4,"recentFormIndex":77.8,"runs":25,"strikeRate":89.3,"wickets":38,"economy":8.41,"recentRuns":0,"recentWickets":11,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200252, 'Mukul Choudhary', 'BAT', false, 260, 43, 'ipl2027_retained', true, 'India', false, null, 0.83, '{"matches":24,"recentMatches":10,"bowlingIndex":45.8,"recentFormIndex":42.2,"runs":8,"strikeRate":100,"wickets":25,"economy":9.58,"recentRuns":2,"recentWickets":9,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200060, 'Sam Curran', 'AR', true, 240, 49, 'ipl2027_retained', true, 'England', true, null, 0.9, '{"matches":64,"recentMatches":5,"battingIndex":48.2,"bowlingIndex":40.6,"recentFormIndex":32.2,"runs":997,"strikeRate":136.4,"wickets":59,"economy":9.74,"recentRuns":114,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200266, 'Shahbaz Ahmed', 'AR', false, 240, 44, 'ipl2027_retained', true, 'India', false, null, 0.9, '{"matches":63,"recentMatches":8,"battingIndex":33.5,"bowlingIndex":25.8,"recentFormIndex":34.8,"runs":603,"strikeRate":123.3,"wickets":27,"economy":9.79,"recentRuns":67,"recentWickets":6,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200263, 'Akshat Raghuwanshi', 'BAT', false, 220, 41, 'ipl2027_retained', true, 'India', false, null, 0.48, '{"matches":3,"recentMatches":3,"battingIndex":27.8,"recentFormIndex":27.8,"runs":29,"strikeRate":116,"wickets":0,"recentRuns":29,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200257, 'Aiden Markram', 'BAT', true, 200, 57, 'ipl2027_retained', true, 'South Africa', true, null, 0.93, '{"matches":69,"recentMatches":25,"battingIndex":58.3,"bowlingIndex":17.1,"recentFormIndex":69.1,"runs":1671,"strikeRate":135.4,"wickets":6,"economy":9.61,"recentRuns":676,"recentWickets":4,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200269, 'Akash Singh', 'BOWL', false, 30, 60, 'ipl2027_retained', true, 'India', false, null, 0.71, '{"matches":12,"recentMatches":5,"bowlingIndex":44.7,"recentFormIndex":63.4,"runs":0,"wickets":13,"economy":9.86,"recentRuns":0,"recentWickets":8,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200271, 'Arjun Tendulkar', 'BOWL', false, 30, 51, 'ipl2027_retained', true, 'India', false, null, 0.48, '{"matches":6,"recentMatches":1,"battingIndex":26.9,"bowlingIndex":35,"recentFormIndex":49.5,"runs":18,"strikeRate":128.6,"wickets":4,"economy":9.28,"recentRuns":5,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200255, 'Arshin Kulkarni', 'BAT', false, 30, 36, 'ipl2027_retained', true, 'India', false, null, 0.47, '{"matches":4,"recentMatches":2,"battingIndex":10,"recentFormIndex":10,"runs":26,"strikeRate":78.8,"wickets":0,"recentRuns":17,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200264, 'Digvesh Singh Rathi', 'BOWL', false, 30, 51, 'ipl2027_retained', true, 'India', false, null, 0.88, '{"matches":23,"recentMatches":23,"bowlingIndex":42.5,"recentFormIndex":42.5,"runs":3,"strikeRate":37.5,"wickets":19,"economy":9.08,"recentRuns":3,"recentWickets":19,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200274, 'Prince Yadav', 'BOWL', false, 30, 54, 'ipl2027_retained', true, 'India', true, null, 0.86, '{"matches":20,"recentMatches":20,"bowlingIndex":46.1,"recentFormIndex":46.1,"runs":5,"strikeRate":45.5,"wickets":19,"economy":9.17,"recentRuns":5,"recentWickets":19,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200171, 'Arshdeep Singh', 'BOWL', false, 1800, 60, 'ipl2027_retained', true, 'India', true, null, 0.95, '{"matches":97,"recentMatches":32,"battingIndex":10,"bowlingIndex":53.9,"recentFormIndex":50.9,"runs":32,"strikeRate":68.1,"wickets":111,"economy":9.19,"recentRuns":3,"recentWickets":35,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200119, 'Jasprit Bumrah', 'BOWL', false, 1800, 70, 'ipl2027_retained', true, 'India', true, null, 0.96, '{"matches":158,"recentMatches":25,"battingIndex":10,"bowlingIndex":71.7,"recentFormIndex":58.4,"runs":75,"strikeRate":87.2,"wickets":190,"economy":7.34,"recentRuns":7,"recentWickets":22,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200141, 'Suryakumar Yadav', 'BAT', false, 1635, 70, 'ipl2027_retained', true, 'India', true, null, 0.97, '{"matches":179,"recentMatches":29,"battingIndex":71.1,"recentFormIndex":89.8,"runs":4581,"strikeRate":148.5,"wickets":0,"economy":8,"recentRuns":987,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200137, 'Rohit Sharma', 'BAT', false, 1630, null, 'ipl2027_retained', true, 'India', true, null, 0, null),
  (200140, 'Tilak Varma', 'BAT', false, 800, 58, 'ipl2027_retained', true, 'India', true, null, 0.93, '{"matches":68,"recentMatches":30,"battingIndex":69.7,"bowlingIndex":25.8,"recentFormIndex":63.8,"runs":1858,"strikeRate":144.7,"wickets":0,"economy":7.64,"recentRuns":702,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200122, 'Naman Dhir', 'BAT', false, 525, 60, 'ipl2027_retained', true, 'India', true, null, 0.91, '{"matches":37,"recentMatches":30,"battingIndex":70.6,"bowlingIndex":15.6,"recentFormIndex":69.3,"runs":710,"strikeRate":164,"wickets":0,"economy":8.77,"recentRuns":570,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200125, 'Will Jacks', 'BAT', true, 525, 56, 'ipl2027_retained', true, 'England', true, null, 0.88, '{"matches":28,"recentMatches":20,"battingIndex":69.9,"bowlingIndex":24.7,"recentFormIndex":60.1,"runs":602,"strikeRate":158.8,"wickets":10,"economy":9.86,"recentRuns":372,"recentWickets":8,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200135, 'Sherfane Rutherford', 'BAT', true, 260, 56, 'ipl2027_retained', true, 'West Indies', true, null, 0.89, '{"matches":31,"recentMatches":21,"battingIndex":53.1,"bowlingIndex":22.8,"recentFormIndex":69.9,"runs":520,"strikeRate":142.9,"wickets":1,"economy":8.63,"recentRuns":414,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200136, 'Mitch Santner', 'AR', true, 200, 49, 'ipl2027_retained', true, 'New Zealand', true, null, 0.88, '{"matches":35,"recentMatches":17,"battingIndex":11.1,"bowlingIndex":57.8,"recentFormIndex":37.2,"runs":136,"strikeRate":110.6,"wickets":30,"economy":7.51,"recentRuns":66,"recentWickets":15,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200139, 'Shardul Thakur', 'BOWL', false, 200, 53, 'ipl2027_retained', true, 'India', true, null, 0.95, '{"matches":114,"recentMatches":19,"battingIndex":28.1,"bowlingIndex":47.6,"recentFormIndex":43.8,"runs":349,"strikeRate":132.7,"wickets":119,"economy":9.57,"recentRuns":42,"recentWickets":25,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200121, 'Quinton de Kock', 'WK', true, 100, 49, 'ipl2027_retained', true, 'South Africa', true, null, 0.94, '{"matches":118,"recentMatches":11,"battingIndex":64.3,"recentFormIndex":64.3,"runs":3444,"strikeRate":134.9,"wickets":0,"recentRuns":284,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200134, 'Ryan Rickelton', 'WK', true, 100, 64, 'ipl2027_retained', true, 'South Africa', true, null, 0.89, '{"matches":26,"recentMatches":26,"battingIndex":90.9,"recentFormIndex":90.9,"runs":836,"strikeRate":168.2,"wickets":0,"recentRuns":836,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200117, 'Corbin Bosch', 'AR', true, 75, 78, 'ipl2027_retained', true, 'South Africa', true, null, 0.74, '{"matches":9,"recentMatches":9,"battingIndex":55.3,"bowlingIndex":70.2,"recentFormIndex":62.7,"runs":97,"strikeRate":154,"wickets":13,"economy":9.2,"recentRuns":97,"recentWickets":13,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200126, 'Ashwani Kumar', 'BOWL', false, 30, 61, 'ipl2027_retained', true, 'India', false, null, 0.76, '{"matches":10,"recentMatches":10,"bowlingIndex":57.1,"recentFormIndex":57.1,"runs":1,"strikeRate":16.7,"wickets":17,"economy":10.95,"recentRuns":1,"recentWickets":17,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200138, 'Raghu Sharma', 'BOWL', false, 30, 39, 'ipl2027_retained', true, 'India', false, null, 0.65, '{"matches":6,"recentMatches":6,"bowlingIndex":23.7,"recentFormIndex":23.7,"runs":0,"wickets":1,"economy":8.67,"recentRuns":0,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200115, 'Rajangad Bawa', 'AR', false, 30, 36, 'ipl2027_retained', true, 'India', false, null, 0.68, '{"matches":8,"recentMatches":6,"battingIndex":14,"bowlingIndex":18,"recentFormIndex":26.5,"runs":35,"strikeRate":109.4,"wickets":2,"economy":12.5,"recentRuns":24,"recentWickets":2,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200183, 'Shreyas Iyer', 'BAT', false, 2675, 73, 'ipl2027_retained', true, 'India', true, null, 0.96, '{"matches":147,"recentMatches":32,"battingIndex":65.9,"recentFormIndex":100,"runs":4233,"strikeRate":136.8,"wickets":0,"economy":7,"recentRuns":1102,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200132, 'Hardik Pandya', 'AR', false, 1800, 60, 'ipl2027_retained', true, 'India', true, null, 0.96, '{"matches":162,"recentMatches":25,"battingIndex":56.2,"bowlingIndex":35.7,"recentFormIndex":43.7,"runs":2964,"strikeRate":146.4,"wickets":82,"economy":9.36,"recentRuns":430,"recentWickets":18,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200177, 'Yuzvendra Chahal', 'BOWL', false, 1800, 63, 'ipl2027_retained', true, 'India', true, null, 0.97, '{"matches":189,"recentMatches":29,"battingIndex":10,"bowlingIndex":67.6,"recentFormIndex":49.5,"runs":37,"strikeRate":43,"wickets":233,"economy":8.05,"recentRuns":0,"recentWickets":28,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200191, 'Marcus Stoinis', 'BAT', true, 1100, 62, 'ipl2027_retained', true, 'Australia', true, null, 0.95, '{"matches":123,"recentMatches":27,"battingIndex":58.6,"bowlingIndex":27.2,"recentFormIndex":78.2,"runs":2242,"strikeRate":147.5,"wickets":46,"economy":9.93,"recentRuns":376,"recentWickets":3,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200190, 'Shashank Singh', 'BAT', false, 550, 59, 'ipl2027_retained', true, 'India', false, null, 0.93, '{"matches":54,"recentMatches":30,"battingIndex":69.1,"bowlingIndex":33,"recentFormIndex":68.2,"runs":905,"strikeRate":161.6,"wickets":5,"economy":9.33,"recentRuns":482,"recentWickets":4,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200180, 'Ben Dwarshuis', 'BOWL', true, 440, 44, 'ipl2027_retained', true, 'Australia', true, null, 0.24, '{"matches":1,"recentMatches":1,"bowlingIndex":15.8,"recentFormIndex":15.8,"runs":0,"wickets":1,"economy":12.75,"recentRuns":0,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200188, 'Prabhsimran Singh', 'WK', false, 400, null, 'ipl2027_retained', true, 'India', false, null, 0, null),
  (200172, 'Priyansh Arya', 'BAT', false, 380, 79, 'ipl2027_retained', true, 'India', false, null, 0.91, '{"matches":31,"recentMatches":31,"battingIndex":100,"recentFormIndex":100,"runs":909,"strikeRate":193,"wickets":0,"recentRuns":909,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200178, 'Cooper Connolly', 'BAT', true, 300, 74, 'ipl2027_retained', true, 'Australia', true, null, 0.81, '{"matches":14,"recentMatches":14,"battingIndex":96.8,"recentFormIndex":96.8,"runs":491,"strikeRate":163.1,"wickets":0,"recentRuns":491,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200174, 'Azmatullah Omarzai', 'AR', true, 240, 62, 'ipl2027_retained', true, 'Afghanistan', true, null, 0.83, '{"matches":20,"recentMatches":13,"battingIndex":48.3,"bowlingIndex":37.9,"recentFormIndex":49.2,"runs":151,"strikeRate":149.5,"wickets":15,"economy":9.63,"recentRuns":109,"recentWickets":11,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200194, 'Vijaykumar Vyshak', 'BOWL', false, 180, 44, 'ipl2027_retained', true, 'India', false, null, 0.86, '{"matches":26,"recentMatches":15,"battingIndex":10,"bowlingIndex":37.7,"recentFormIndex":32.1,"runs":16,"strikeRate":100,"wickets":26,"economy":10.47,"recentRuns":2,"recentWickets":13,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200192, 'Yash Thakur', 'BOWL', false, 160, 38, 'ipl2027_retained', true, 'India', true, null, 0.77, '{"matches":22,"recentMatches":3,"bowlingIndex":43.3,"recentFormIndex":15.6,"runs":0,"wickets":27,"economy":10.6,"recentRuns":0,"recentWickets":3,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200176, 'Harpreet Brar', 'BOWL', false, 150, 67, 'ipl2027_retained', true, 'India', false, null, 0.89, '{"matches":51,"recentMatches":10,"battingIndex":22.3,"bowlingIndex":50.3,"recentFormIndex":67.5,"runs":249,"strikeRate":120.9,"wickets":37,"economy":8,"recentRuns":16,"recentWickets":12,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200224, 'Gurnoor Brar', 'BOWL', false, 130, 47, 'ipl2027_retained', true, 'India', true, null, 0.11, '{"matches":1,"recentMatches":0,"bowlingIndex":10,"runs":0,"wickets":0,"economy":14,"recentRuns":0,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200193, 'Vishnu Vinod', 'BAT', false, 95, 50, 'ipl2027_retained', true, 'India', false, null, 0.52, '{"matches":7,"recentMatches":1,"battingIndex":16.2,"recentFormIndex":75.1,"runs":71,"strikeRate":109.2,"wickets":0,"recentRuns":15,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200175, 'Xavier Bartlett', 'BOWL', true, 80, 28, 'ipl2027_retained', true, 'Australia', true, null, 0.8, '{"matches":13,"recentMatches":13,"battingIndex":37.9,"bowlingIndex":13.7,"recentFormIndex":13.7,"runs":40,"strikeRate":142.9,"wickets":7,"economy":11.13,"recentRuns":40,"recentWickets":7,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200182, 'Harnoor Singh', 'BAT', false, 30, null, 'ipl2027_retained', true, 'India', false, null, 0, null),
  (200185, 'Musheer Khan', 'BAT', false, 30, 43, 'ipl2027_retained', true, 'India', false, null, 0.24, '{"matches":1,"recentMatches":1,"bowlingIndex":10,"recentFormIndex":10,"runs":0,"strikeRate":0,"wickets":1,"economy":13.5,"recentRuns":0,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200067, 'Yashasvi Jaiswal', 'BAT', false, 1800, 69, 'ipl2027_retained', true, 'India', true, null, 0.94, '{"matches":82,"recentMatches":30,"battingIndex":80,"recentFormIndex":84.5,"runs":2593,"strikeRate":152.8,"wickets":0,"economy":36,"recentRuns":986,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200068, 'Dhruv Jurel', 'WK', false, 1400, 55, 'ipl2027_retained', true, 'India', true, null, 0.93, '{"matches":57,"recentMatches":30,"battingIndex":67.4,"recentFormIndex":77.7,"runs":1195,"strikeRate":154.2,"wickets":0,"recentRuns":848,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200066, 'Ravindra Jadeja', 'AR', false, 1400, 67, 'ipl2027_retained', true, 'India', false, null, 0.97, '{"matches":267,"recentMatches":28,"battingIndex":41.8,"bowlingIndex":52.5,"recentFormIndex":49.9,"runs":3526,"strikeRate":130.6,"wickets":180,"economy":7.71,"recentRuns":567,"recentWickets":20,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200061, 'Riyan Parag', 'AR', false, 1400, 65, 'ipl2027_retained', true, 'India', true, null, 0.95, '{"matches":97,"recentMatches":28,"battingIndex":58.4,"bowlingIndex":16.9,"recentFormIndex":53.1,"runs":1879,"strikeRate":144.3,"wickets":9,"economy":9.69,"recentRuns":706,"recentWickets":5,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200056, 'Jofra Archer', 'BOWL', true, 1250, 66, 'ipl2027_retained', true, 'England', true, null, 0.93, '{"matches":68,"recentMatches":28,"battingIndex":36.1,"bowlingIndex":65,"recentFormIndex":56.3,"runs":326,"strikeRate":144.9,"wickets":84,"economy":8.22,"recentRuns":127,"recentWickets":36,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200267, 'Mohammad Shami', 'BOWL', false, 800, 51, 'ipl2027_retained', true, 'India', true, null, 0.95, '{"matches":132,"recentMatches":22,"battingIndex":10,"bowlingIndex":56.1,"recentFormIndex":35.5,"runs":115,"strikeRate":103.6,"wickets":145,"economy":8.66,"recentRuns":41,"recentWickets":18,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200057, 'Ravi Bishnoi', 'BOWL', false, 720, 51, 'ipl2027_retained', true, 'India', true, null, 0.94, '{"matches":86,"recentMatches":20,"battingIndex":10,"bowlingIndex":54.4,"recentFormIndex":36.5,"runs":45,"strikeRate":65.2,"wickets":83,"economy":8.36,"recentRuns":13,"recentWickets":20,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200079, 'Sandeep Sharma', 'BOWL', false, 400, 50, 'ipl2027_retained', true, 'India', true, null, 0.95, '{"matches":142,"recentMatches":16,"battingIndex":10,"bowlingIndex":59.3,"recentFormIndex":31.3,"runs":60,"strikeRate":80,"wickets":151,"economy":8.17,"recentRuns":6,"recentWickets":14,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200058, 'Nandre Burger', 'BOWL', true, 350, 53, 'ipl2027_retained', true, 'South Africa', true, null, 0.82, '{"matches":18,"recentMatches":13,"bowlingIndex":49.5,"recentFormIndex":42.2,"runs":14,"strikeRate":155.6,"wickets":21,"economy":9.67,"recentRuns":14,"recentWickets":14,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200077, 'Dasun Shanaka', 'BAT', true, 200, null, 'ipl2027_retained', true, 'Sri Lanka', true, null, 0, null),
  (200081, 'Vaibhav Sooryavanshi', 'BAT', false, 110, null, 'ipl2027_retained', true, 'India', true, null, 0, null),
  (200064, 'Donovan Ferreira', 'BAT', true, 100, 64, 'ipl2027_retained', true, 'South Africa', true, null, 0.84, '{"matches":18,"recentMatches":16,"battingIndex":73.1,"bowlingIndex":10,"recentFormIndex":80.8,"runs":326,"strikeRate":170.7,"wickets":1,"economy":13.67,"recentRuns":318,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200071, 'Sushant Mishra', 'BOWL', false, 90, 48, 'ipl2027_retained', true, 'India', false, null, 0.38, '{"matches":2,"recentMatches":2,"bowlingIndex":35.3,"recentFormIndex":35.3,"runs":1,"strikeRate":33.3,"wickets":2,"economy":10.58,"recentRuns":1,"recentWickets":2,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200063, 'Shubham Dubey', 'BAT', false, 80, null, 'ipl2027_retained', true, 'India', false, null, 0, null),
  (200268, 'Manimaran Siddharth', 'BOWL', false, 75, 58, 'ipl2027_retained', true, 'India', false, null, 0.69, '{"matches":9,"recentMatches":6,"bowlingIndex":48.3,"recentFormIndex":55.8,"runs":0,"wickets":9,"economy":9.13,"recentRuns":0,"recentWickets":8,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200072, 'Aman Rao', 'BAT', false, 30, null, 'ipl2027_retained', true, 'India', false, null, 0, null),
  (200078, 'Brijesh Sharma', 'BOWL', false, 30, 52, 'ipl2027_retained', true, 'India', false, null, 0.8, '{"matches":13,"recentMatches":13,"bowlingIndex":44.3,"recentFormIndex":44.3,"runs":2,"strikeRate":50,"wickets":14,"economy":9.89,"recentRuns":2,"recentWickets":14,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200073, 'Lhuan-dré Pretorius', 'BAT', true, 30, 38, 'ipl2027_retained', true, 'South Africa', true, null, 0.38, '{"matches":2,"recentMatches":2,"recentFormIndex":10,"runs":7,"strikeRate":87.5,"wickets":0,"recentRuns":7,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200074, 'Yash Punja', 'BOWL', false, 30, 57, 'ipl2027_retained', true, 'India', false, null, 0.71, '{"matches":8,"recentMatches":8,"bowlingIndex":51.3,"recentFormIndex":51.3,"runs":0,"wickets":9,"economy":9.3,"recentRuns":0,"recentWickets":9,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200208, 'Virat Kohli', 'BAT', false, 2100, 75, 'ipl2027_retained', true, 'India', true, null, 0.98, '{"matches":282,"recentMatches":31,"battingIndex":72.2,"bowlingIndex":20.9,"recentFormIndex":100,"runs":9346,"strikeRate":134.9,"wickets":4,"economy":8.8,"recentRuns":1332,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200206, 'Josh Hazlewood', 'BOWL', true, 1250, 71, 'ipl2027_retained', true, 'Australia', true, null, 0.92, '{"matches":52,"recentMatches":25,"battingIndex":10,"bowlingIndex":66.7,"recentFormIndex":64.8,"runs":19,"strikeRate":63.3,"wickets":72,"economy":8.62,"recentRuns":0,"recentWickets":37,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200214, 'Phil Salt', 'BAT', true, 1150, 75, 'ipl2027_retained', true, 'England', true, null, 0.9, '{"matches":40,"recentMatches":19,"battingIndex":93.8,"recentFormIndex":93.7,"runs":1258,"strikeRate":174.5,"wickets":0,"recentRuns":605,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200215, 'Jitesh Sharma', 'WK', false, 1100, null, 'ipl2027_retained', true, 'India', true, null, 0, null),
  (200213, 'Rajat Patidar', 'BAT', false, 1100, 71, 'ipl2027_retained', true, 'India', true, null, 0.93, '{"matches":57,"recentMatches":30,"battingIndex":86.6,"recentFormIndex":87.2,"runs":1612,"strikeRate":164.5,"wickets":0,"recentRuns":813,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200197, 'Bhuvneshwar Kumar', 'BOWL', false, 1075, 76, 'ipl2027_retained', true, 'India', true, null, 0.97, '{"matches":206,"recentMatches":30,"battingIndex":10,"bowlingIndex":64.6,"recentFormIndex":71.5,"runs":354,"strikeRate":93.9,"wickets":226,"economy":7.71,"recentRuns":48,"recentWickets":45,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200207, 'Venkatesh Iyer', 'BAT', false, 700, 63, 'ipl2027_retained', true, 'India', true, null, 0.92, '{"matches":68,"recentMatches":18,"battingIndex":65.4,"bowlingIndex":11.2,"recentFormIndex":79.7,"runs":1677,"strikeRate":142,"wickets":3,"economy":10.59,"recentRuns":351,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200200, 'Rasikh Dar', 'BOWL', false, 600, null, 'ipl2027_retained', true, 'India', false, null, 0, null),
  (200212, 'Krunal Pandya', 'AR', false, 575, 72, 'ipl2027_retained', true, 'India', true, null, 0.96, '{"matches":158,"recentMatches":31,"battingIndex":42.1,"bowlingIndex":52.5,"recentFormIndex":55.1,"runs":1982,"strikeRate":133.8,"wickets":107,"economy":7.57,"recentRuns":335,"recentWickets":31,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200202, 'Yash Dayal', 'BOWL', false, 500, 49, 'ipl2027_retained', true, 'India', false, null, 0.89, '{"matches":43,"recentMatches":15,"bowlingIndex":42.6,"recentFormIndex":39.4,"runs":4,"strikeRate":44.4,"wickets":41,"economy":9.58,"recentRuns":4,"recentWickets":13,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200201, 'Tim David', 'BAT', true, 300, 68, 'ipl2027_retained', true, 'Australia', true, null, 0.93, '{"matches":66,"recentMatches":28,"battingIndex":75.8,"recentFormIndex":83.9,"runs":1151,"strikeRate":177.1,"wickets":0,"economy":18,"recentRuns":492,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200216, 'Suyash Sharma', 'BOWL', false, 260, 47, 'ipl2027_retained', true, 'India', false, null, 0.91, '{"matches":39,"recentMatches":26,"bowlingIndex":39.4,"recentFormIndex":37,"runs":0,"wickets":27,"economy":8.89,"recentRuns":0,"recentWickets":17,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200211, 'Devdutt Padikkal', 'BAT', false, 200, 62, 'ipl2027_retained', true, 'India', true, null, 0.94, '{"matches":90,"recentMatches":26,"battingIndex":57.1,"recentFormIndex":80.7,"runs":2270,"strikeRate":133.1,"wickets":0,"recentRuns":711,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200204, 'Jacob Duffy', 'BOWL', true, 200, 55, 'ipl2027_retained', true, 'New Zealand', true, null, 0.65, '{"matches":6,"recentMatches":6,"bowlingIndex":49.9,"recentFormIndex":49.9,"runs":0,"wickets":9,"economy":10.96,"recentRuns":0,"recentWickets":9,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200220, 'Nuwan Thushara', 'BOWL', true, 160, 62, 'ipl2027_retained', true, 'Sri Lanka', true, null, 0.54, '{"matches":8,"recentMatches":1,"bowlingIndex":50.1,"recentFormIndex":72,"runs":0,"wickets":9,"economy":9.43,"recentRuns":0,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200217, 'Romario Shepherd', 'AR', true, 150, 52, 'ipl2027_retained', true, 'West Indies', true, null, 0.89, '{"matches":33,"recentMatches":23,"battingIndex":65.6,"bowlingIndex":10.5,"recentFormIndex":39.3,"runs":268,"strikeRate":175.2,"wickets":17,"economy":11.77,"recentRuns":153,"recentWickets":13,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200199, 'Jordan Cox', 'BAT', true, 75, null, 'ipl2027_retained', true, 'England', true, null, 0, null),
  (200218, 'Abhinandan Singh', 'BOWL', false, 30, 39, 'ipl2027_retained', true, 'India', false, null, 0.48, '{"matches":3,"recentMatches":3,"bowlingIndex":16.9,"recentFormIndex":16.9,"runs":0,"wickets":3,"economy":12.62,"recentRuns":0,"recentWickets":3,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200198, 'Kanishk Chouhan', 'BOWL', false, 30, null, 'ipl2027_retained', true, 'India', false, null, 0, null),
  (200210, 'Vicky Ostwal', 'BOWL', false, 30, null, 'ipl2027_retained', true, 'India', false, null, 0, null),
  (200014, 'Heinrich Klaasen', 'WK', true, 2300, 69, 'ipl2027_retained', true, 'South Africa', true, null, 0.93, '{"matches":64,"recentMatches":29,"battingIndex":94.7,"recentFormIndex":100,"runs":2104,"strikeRate":166.7,"wickets":0,"recentRuns":1111,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200006, 'Pat Cummins', 'BOWL', true, 1800, 59, 'ipl2027_retained', true, 'Australia', true, null, 0.93, '{"matches":80,"recentMatches":22,"battingIndex":48.4,"bowlingIndex":53.6,"recentFormIndex":50.3,"runs":642,"strikeRate":152.5,"wickets":87,"economy":8.89,"recentRuns":127,"recentWickets":24,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200025, 'Abhishek Sharma', 'BAT', false, 1400, 77, 'ipl2027_retained', true, 'India', true, null, 0.94, '{"matches":92,"recentMatches":29,"battingIndex":83.9,"bowlingIndex":24.1,"recentFormIndex":100,"runs":2379,"strikeRate":171.3,"wickets":11,"economy":9.04,"recentRuns":1002,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200013, 'Ishan Kishan', 'WK', false, 1125, 62, 'ipl2027_retained', true, 'India', true, null, 0.96, '{"matches":134,"recentMatches":29,"battingIndex":68.6,"recentFormIndex":95.4,"runs":3600,"strikeRate":143.5,"wickets":0,"economy":24,"recentRuns":956,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200021, 'Nitish Kumar Reddy', 'AR', false, 600, 53, 'ipl2027_retained', true, 'India', true, null, 0.91, '{"matches":42,"recentMatches":27,"battingIndex":60.2,"bowlingIndex":16.6,"recentFormIndex":40.3,"runs":787,"strikeRate":145.5,"wickets":13,"economy":10.65,"recentRuns":484,"recentWickets":10,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200039, 'Thangarasu Natarajan', 'BOWL', false, 500, 34, 'ipl2027_retained', true, 'India', true, null, 0.92, '{"matches":74,"recentMatches":13,"bowlingIndex":47.8,"recentFormIndex":10.3,"runs":4,"strikeRate":57.1,"wickets":73,"economy":9.19,"recentRuns":1,"recentWickets":6,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200083, 'Khaleel Ahmed', 'BOWL', false, 480, 56, 'ipl2027_retained', true, 'India', true, null, 0.93, '{"matches":76,"recentMatches":19,"bowlingIndex":57,"recentFormIndex":42.7,"runs":2,"strikeRate":22.2,"wickets":91,"economy":8.96,"recentRuns":1,"recentWickets":17,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200089, 'Nathan Ellis', 'BOWL', true, 200, 55, 'ipl2027_retained', true, 'Australia', true, null, 0.7, '{"matches":17,"recentMatches":1,"battingIndex":10,"bowlingIndex":56.7,"recentFormIndex":45,"runs":19,"strikeRate":76,"wickets":19,"economy":8.67,"recentRuns":0,"recentWickets":1,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200003, 'Salil Arora', 'WK', false, 150, 54, 'ipl2027_retained', true, 'India', false, null, 0.24, '{"matches":1,"recentMatches":1,"battingIndex":94.6,"recentFormIndex":94.6,"runs":35,"strikeRate":166.7,"wickets":0,"recentRuns":35,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200007, 'Eshan Malinga', 'BOWL', true, 120, 70, 'ipl2027_retained', true, 'Sri Lanka', false, null, 0.87, '{"matches":22,"recentMatches":22,"battingIndex":10,"bowlingIndex":65.7,"recentFormIndex":65.7,"runs":7,"strikeRate":41.2,"wickets":33,"economy":9.2,"recentRuns":7,"recentWickets":33,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200004, 'Brydon Carse', 'AR', true, 100, null, 'ipl2027_retained', true, 'England', true, null, 0, null),
  (200029, 'Aniket Verma', 'BAT', false, 30, 53, 'ipl2027_retained', true, 'India', false, null, 0.88, '{"matches":24,"recentMatches":24,"battingIndex":59,"recentFormIndex":59,"runs":315,"strikeRate":160.7,"wickets":0,"recentRuns":315,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200008, 'Harsh Dubey', 'BOWL', false, 30, 53, 'ipl2027_retained', true, 'India', true, null, 0.77, '{"matches":11,"recentMatches":11,"bowlingIndex":45.4,"recentFormIndex":45.4,"runs":13,"strikeRate":144.4,"wickets":13,"economy":10.19,"recentRuns":13,"recentWickets":13,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200010, 'Krains Fuletra', 'BOWL', false, 30, null, 'ipl2027_retained', true, 'India', false, null, 0, null),
  (200012, 'Praful Hinge', 'BOWL', false, 30, 63, 'ipl2027_retained', true, 'India', false, null, 0.69, '{"matches":7,"recentMatches":7,"bowlingIndex":60.9,"recentFormIndex":60.9,"runs":3,"strikeRate":33.3,"wickets":14,"economy":11.73,"recentRuns":3,"recentWickets":14,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200026, 'Ravichandran Smaran', 'BAT', false, 30, 30, 'ipl2027_retained', true, 'India', false, null, 0.65, '{"matches":6,"recentMatches":6,"battingIndex":10,"recentFormIndex":10,"runs":19,"strikeRate":76,"wickets":0,"recentRuns":19,"recentWickets":0,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200024, 'Sakib Hussain', 'BOWL', false, 30, 63, 'ipl2027_retained', true, 'India', false, null, 0.77, '{"matches":11,"recentMatches":11,"bowlingIndex":58.5,"recentFormIndex":58.5,"runs":5,"strikeRate":71.4,"wickets":15,"economy":9.45,"recentRuns":5,"recentWickets":15,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb),
  (200016, 'Shivang Kumar', 'BAT', false, 30, 30, 'ipl2027_retained', true, 'India', false, null, 0.8, '{"matches":13,"recentMatches":13,"battingIndex":18,"bowlingIndex":32.9,"recentFormIndex":18,"runs":53,"strikeRate":115.2,"wickets":9,"economy":9.62,"recentRuns":53,"recentWickets":9,"source":"Cricsheet IPL JSON (ODC-By, 2025/2026 recent)","updatedAt":"2026-05-31"}'::jsonb)
on conflict (id) do update set
  name = excluded.name,
  role = excluded.role,
  overseas = excluded.overseas,
  base_price = excluded.base_price,
  rating = excluded.rating,
  pool_type = excluded.pool_type,
  verified = excluded.verified,
  nationality = excluded.nationality,
  capped = excluded.capped,
  confidence = excluded.confidence,
  stats = excluded.stats;

delete from public.ipl2027_retained;
insert into public.ipl2027_retained (team_id, player_id, retention_price_l, acquisition_type)
values
  ('CSK', 200092, 1800, 'retained'),
  ('CSK', 200108, 1800, 'retained'),
  ('CSK', 200109, 1420, 'retained'),
  ('CSK', 200088, 1200, 'retained'),
  ('CSK', 200104, 1000, 'retained'),
  ('CSK', 200085, 520, 'retained'),
  ('CSK', 200099, 340, 'retained'),
  ('CSK', 200009, 300, 'traded'),
  ('CSK', 200084, 220, 'retained'),
  ('CSK', 200095, 220, 'retained'),
  ('CSK', 200097, 200, 'retained'),
  ('CSK', 200106, 150, 'retained'),
  ('CSK', 200101, 75, 'retained'),
  ('CSK', 200103, 30, 'retained'),
  ('CSK', 200086, 30, 'retained'),
  ('CSK', 200093, 30, 'retained'),
  ('CSK', 200094, 30, 'retained'),
  ('CSK', 200107, 30, 'retained'),
  ('DC', 200043, 1650, 'retained'),
  ('DC', 200261, 1500, 'traded'),
  ('DC', 200045, 1400, 'retained'),
  ('DC', 200052, 1000, 'retained'),
  ('DC', 200037, 840, 'retained'),
  ('DC', 200034, 800, 'retained'),
  ('DC', 200048, 380, 'retained'),
  ('DC', 200036, 200, 'retained'),
  ('DC', 200033, 200, 'retained'),
  ('DC', 200040, 200, 'retained'),
  ('DC', 200047, 95, 'retained'),
  ('DC', 200049, 75, 'retained'),
  ('DC', 200041, 50, 'retained'),
  ('DC', 200053, 40, 'retained'),
  ('DC', 200002, 40, 'traded'),
  ('DC', 200054, 30, 'retained'),
  ('GT', 200235, 1800, 'retained'),
  ('GT', 200227, 1650, 'retained'),
  ('GT', 200225, 1575, 'retained'),
  ('GT', 200243, 1225, 'retained'),
  ('GT', 200234, 1075, 'retained'),
  ('GT', 200230, 950, 'retained'),
  ('GT', 200238, 850, 'retained'),
  ('GT', 200228, 700, 'retained'),
  ('GT', 200022, 400, 'traded'),
  ('GT', 200245, 400, 'retained'),
  ('GT', 200246, 320, 'retained'),
  ('GT', 200232, 200, 'retained'),
  ('GT', 200237, 200, 'retained'),
  ('GT', 200223, 200, 'retained'),
  ('GT', 200222, 130, 'retained'),
  ('GT', 200189, 100, 'traded'),
  ('GT', 200240, 90, 'retained'),
  ('GT', 200248, 75, 'retained'),
  ('GT', 200231, 65, 'retained'),
  ('GT', 200236, 30, 'retained'),
  ('GT', 200244, 30, 'retained'),
  ('GT', 200242, 30, 'retained'),
  ('KKR', 200148, 2520, 'retained'),
  ('KKR', 200165, 1300, 'retained'),
  ('KKR', 200152, 1200, 'retained'),
  ('KKR', 200144, 1200, 'retained'),
  ('KKR', 200159, 400, 'retained'),
  ('KKR', 200158, 400, 'retained'),
  ('KKR', 200156, 300, 'retained'),
  ('KKR', 200142, 200, 'retained'),
  ('KKR', 200143, 180, 'retained'),
  ('KKR', 200155, 150, 'retained'),
  ('KKR', 200164, 150, 'retained'),
  ('KKR', 200153, 75, 'retained'),
  ('KKR', 200162, 40, 'retained'),
  ('KKR', 200169, 30, 'retained'),
  ('KKR', 200167, 30, 'retained'),
  ('KKR', 200160, 30, 'retained'),
  ('KKR', 200147, 30, 'retained'),
  ('LSG', 200262, 2100, 'retained'),
  ('LSG', 200055, 1325, 'traded'),
  ('LSG', 200273, 1100, 'retained'),
  ('LSG', 200254, 860, 'retained'),
  ('LSG', 200265, 420, 'retained'),
  ('LSG', 200250, 400, 'retained'),
  ('LSG', 200259, 400, 'retained'),
  ('LSG', 200252, 260, 'retained'),
  ('LSG', 200060, 240, 'traded'),
  ('LSG', 200266, 240, 'retained'),
  ('LSG', 200263, 220, 'retained'),
  ('LSG', 200257, 200, 'retained'),
  ('LSG', 200269, 30, 'retained'),
  ('LSG', 200271, 30, 'retained'),
  ('LSG', 200255, 30, 'retained'),
  ('LSG', 200264, 30, 'retained'),
  ('LSG', 200274, 30, 'retained'),
  ('MI', 200171, 1800, 'traded'),
  ('MI', 200119, 1800, 'retained'),
  ('MI', 200141, 1635, 'retained'),
  ('MI', 200137, 1630, 'retained'),
  ('MI', 200140, 800, 'retained'),
  ('MI', 200122, 525, 'retained'),
  ('MI', 200125, 525, 'retained'),
  ('MI', 200135, 260, 'retained'),
  ('MI', 200136, 200, 'retained'),
  ('MI', 200139, 200, 'retained'),
  ('MI', 200121, 100, 'retained'),
  ('MI', 200134, 100, 'retained'),
  ('MI', 200117, 75, 'retained'),
  ('MI', 200126, 30, 'retained'),
  ('MI', 200138, 30, 'retained'),
  ('MI', 200115, 30, 'retained'),
  ('PBKS', 200183, 2675, 'retained'),
  ('PBKS', 200132, 1800, 'traded'),
  ('PBKS', 200177, 1800, 'retained'),
  ('PBKS', 200191, 1100, 'retained'),
  ('PBKS', 200190, 550, 'retained'),
  ('PBKS', 200180, 440, 'retained'),
  ('PBKS', 200188, 400, 'retained'),
  ('PBKS', 200172, 380, 'retained'),
  ('PBKS', 200178, 300, 'retained'),
  ('PBKS', 200174, 240, 'retained'),
  ('PBKS', 200194, 180, 'retained'),
  ('PBKS', 200192, 160, 'retained'),
  ('PBKS', 200176, 150, 'retained'),
  ('PBKS', 200224, 130, 'traded'),
  ('PBKS', 200193, 95, 'retained'),
  ('PBKS', 200175, 80, 'retained'),
  ('PBKS', 200182, 30, 'retained'),
  ('PBKS', 200185, 30, 'retained'),
  ('RR', 200067, 1800, 'retained'),
  ('RR', 200068, 1400, 'retained'),
  ('RR', 200066, 1400, 'retained'),
  ('RR', 200061, 1400, 'retained'),
  ('RR', 200056, 1250, 'retained'),
  ('RR', 200267, 800, 'traded'),
  ('RR', 200057, 720, 'retained'),
  ('RR', 200079, 400, 'retained'),
  ('RR', 200058, 350, 'retained'),
  ('RR', 200077, 200, 'retained'),
  ('RR', 200081, 110, 'retained'),
  ('RR', 200064, 100, 'retained'),
  ('RR', 200071, 90, 'retained'),
  ('RR', 200063, 80, 'retained'),
  ('RR', 200268, 75, 'traded'),
  ('RR', 200072, 30, 'retained'),
  ('RR', 200078, 30, 'retained'),
  ('RR', 200073, 30, 'retained'),
  ('RR', 200074, 30, 'retained'),
  ('RCB', 200208, 2100, 'retained'),
  ('RCB', 200206, 1250, 'retained'),
  ('RCB', 200214, 1150, 'retained'),
  ('RCB', 200215, 1100, 'retained'),
  ('RCB', 200213, 1100, 'retained'),
  ('RCB', 200197, 1075, 'retained'),
  ('RCB', 200207, 700, 'retained'),
  ('RCB', 200200, 600, 'retained'),
  ('RCB', 200212, 575, 'retained'),
  ('RCB', 200202, 500, 'retained'),
  ('RCB', 200201, 300, 'retained'),
  ('RCB', 200216, 260, 'retained'),
  ('RCB', 200211, 200, 'retained'),
  ('RCB', 200204, 200, 'retained'),
  ('RCB', 200220, 160, 'retained'),
  ('RCB', 200217, 150, 'retained'),
  ('RCB', 200199, 75, 'retained'),
  ('RCB', 200218, 30, 'retained'),
  ('RCB', 200198, 30, 'retained'),
  ('RCB', 200210, 30, 'retained'),
  ('SRH', 200014, 2300, 'retained'),
  ('SRH', 200006, 1800, 'retained'),
  ('SRH', 200025, 1400, 'retained'),
  ('SRH', 200013, 1125, 'retained'),
  ('SRH', 200021, 600, 'retained'),
  ('SRH', 200039, 500, 'traded'),
  ('SRH', 200083, 480, 'traded'),
  ('SRH', 200089, 200, 'traded'),
  ('SRH', 200003, 150, 'retained'),
  ('SRH', 200007, 120, 'retained'),
  ('SRH', 200004, 100, 'retained'),
  ('SRH', 200029, 30, 'retained'),
  ('SRH', 200008, 30, 'retained'),
  ('SRH', 200010, 30, 'retained'),
  ('SRH', 200012, 30, 'retained'),
  ('SRH', 200026, 30, 'retained'),
  ('SRH', 200024, 30, 'retained'),
  ('SRH', 200016, 30, 'retained');

select setval('public.players_id_seq', greatest((select coalesce(max(id), 1) from public.players), 300000));

-- ============================================================================
-- 4. UPDATE CREATE_ROOM: PRE-LOAD RETAINED/TRADED SQUADS FOR IPL 2027
-- ============================================================================
create or replace function public.create_room(
  p_mode text default 'mega',
  p_is_private boolean default true,
  p_host_name text default 'Host',
  p_rules jsonb default null
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_code text;
  v_room_id uuid;
  v_player_ids bigint[];
  v_team text;
  v_host_name text;
  v_purse integer := 12000;
  v_min_squad integer := 18;
  v_max_squad integer := 25;
  v_max_overseas integer := 8;
  v_retentions integer := 0;
  v_min_base integer := 30;
  v_timer_sec integer := 15;
  v_extend_sec integer := 5;
  v_i100 integer := 5;
  v_i200 integer := 10;
  v_i500 integer := 20;
  v_iover integer := 25;
  v_is_custom boolean := true;
  v_label text := 'Custom rules (not official IPL rules)';
  v_teams text[] := array['CSK','DC','GT','KKR','LSG','MI','PBKS','RR','RCB','SRH'];
  v_team_purse integer;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  if p_mode not in ('replay_2027', 'mega') then
    return jsonb_build_object('error', 'Invalid auction mode');
  end if;

  v_host_name := left(regexp_replace(coalesce(trim(p_host_name), ''), '\s+', ' ', 'g'), 24);
  if v_host_name = '' then
    v_host_name := 'Host';
  end if;

  if p_mode = 'replay_2027' then
    v_purse := 13000;
    v_min_squad := 18;
    v_max_squad := 25;
    v_max_overseas := 8;
    v_retentions := 0;
    v_min_base := 30;
    v_is_custom := false;
    v_label := 'IPL 2027 pre-auction (295 pool + 181 retained)';

    select array_agg(id order by coalesce(set_number, 999), id) into v_player_ids
    from public.players
    where pool_type = 'replay_2027';

    if v_player_ids is null or array_length(v_player_ids, 1) = 0 then
      return jsonb_build_object('error', 'IPL 2027 player pool is empty. Run migration 0003.');
    end if;
  else
    if p_rules is not null and jsonb_typeof(p_rules) = 'object' then
      v_purse := coalesce((p_rules->>'purse')::integer, 12000);
      v_min_squad := coalesce((p_rules->>'minSquad')::integer, 18);
      v_max_squad := coalesce((p_rules->>'maxSquad')::integer, 25);
      v_max_overseas := coalesce((p_rules->>'maxOverseas')::integer, 8);
      v_retentions := coalesce((p_rules->>'retentions')::integer, 0);
      v_min_base := coalesce((p_rules->>'minBase')::integer, 30);
      v_timer_sec := coalesce((p_rules->>'timerSec')::integer, 15);
      v_extend_sec := coalesce((p_rules->>'extendSec')::integer, 5);
      if p_rules ? 'increments' and jsonb_typeof(p_rules->'increments') = 'object' then
        v_i100 := coalesce((p_rules->'increments'->>'under100')::integer, 5);
        v_i200 := coalesce((p_rules->'increments'->>'under200')::integer, 10);
        v_i500 := coalesce((p_rules->'increments'->>'under500')::integer, 20);
        v_iover := coalesce((p_rules->'increments'->>'over500')::integer, 25);
      end if;
    end if;

    if v_purse < 1000 or v_purse > 50000 then
      return jsonb_build_object('error', 'Purse must be between ₹1,000L and ₹50,000L.');
    end if;
    if v_min_squad < 1 or v_min_squad > 30 then
      return jsonb_build_object('error', 'Minimum squad size must be between 1 and 30.');
    end if;
    if v_max_squad < 2 or v_max_squad > 35 then
      return jsonb_build_object('error', 'Maximum squad size must be between 2 and 35.');
    end if;
    if v_min_squad > v_max_squad then
      return jsonb_build_object('error', 'Minimum squad size cannot exceed maximum squad size.');
    end if;
    if v_max_overseas < 0 or v_max_overseas > v_max_squad then
      return jsonb_build_object('error', 'Overseas limit must be between 0 and maximum squad size.');
    end if;
    if v_retentions < 0 or v_retentions > least(10, v_max_squad) then
      return jsonb_build_object('error', 'Retentions must be between 0 and 10 (and <= max squad).');
    end if;
    if v_min_base < 5 or v_min_base > 500 then
      return jsonb_build_object('error', 'Minimum base reserve must be between ₹5L and ₹500L.');
    end if;
    if v_timer_sec < 5 or v_timer_sec > 60 then
      return jsonb_build_object('error', 'Lot timer must be between 5 and 60 seconds.');
    end if;
    if v_extend_sec < 0 or v_extend_sec > 15 then
      return jsonb_build_object('error', 'Bid extension must be between 0 and 15 seconds.');
    end if;
    if v_i100 < 1 or v_i100 > 200 or v_i200 < 1 or v_i200 > 200 or v_i500 < 1 or v_i500 > 200 or v_iover < 1 or v_iover > 200 then
      return jsonb_build_object('error', 'Bid increments must be integers between ₹1L and ₹200L.');
    end if;

    select array_agg(id order by id) into v_player_ids
    from public.players
    where pool_type = 'mega';
  end if;

  loop
    v_code := lpad(floor(random() * 900000 + 100000)::text, 6, '0');
    exit when not exists (select 1 from public.rooms where code = v_code);
  end loop;

  insert into public.rooms (
    code, host_id, host_name, mode, is_private, purse_limit,
    min_squad, max_squad, max_overseas, retentions, min_base,
    timer_ms, extend_ms, inc_under_100, inc_under_200, inc_under_500, inc_over_500,
    is_custom_rules, rules_label, player_ids, last_activity_at
  )
  values (
    v_code, v_uid, v_host_name, p_mode, p_is_private, v_purse,
    v_min_squad, v_max_squad, v_max_overseas, v_retentions, v_min_base,
    v_timer_sec * 1000, v_extend_sec * 1000, v_i100, v_i200, v_i500, v_iover,
    v_is_custom, v_label, coalesce(v_player_ids, '{}'), now()
  )
  returning id into v_room_id;

  foreach v_team in array v_teams loop
    if p_mode = 'replay_2027' then
      v_team_purse := case v_team
        when 'CSK' then 3405
        when 'DC' then 3950
        when 'GT' then 905
        when 'KKR' then 4165
        when 'LSG' then 5085
        when 'MI' then 3025
        when 'PBKS' then 2460
        when 'RR' then 2705
        when 'RCB' then 1415
        when 'SRH' then 4015
        else v_purse
      end;
    else
      v_team_purse := v_purse;
    end if;

    insert into public.room_teams (room_id, team_id, purse)
    values (v_room_id, v_team, v_team_purse);
  end loop;

  if p_mode = 'replay_2027' then
    -- Pre-load ALL 181 retained/traded players so squad size, overseas limits,
    -- minimum-squad reserve, and rankings reflect the real pre-auction state!
    insert into public.squad_players (room_id, team_id, player_id, price, lot_index, is_retained)
    select v_room_id, r.team_id, r.player_id, r.retention_price_l, -1, true
    from public.ipl2027_retained r;
  end if;

  return jsonb_build_object('error', null, 'code', v_code, 'room_id', v_room_id);
end;
$$;

-- ============================================================================
-- 5. FIX COMPUTE_ROOM_RESULTS: USE REAL stats->>'recentFormIndex' FOR FORM
-- ============================================================================
create or replace function public.compute_room_results(p_room_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.room_results where room_id = p_room_id;

  with team_stats as (
    select
      rt.team_id,
      rt.purse,
      (select count(*)::integer from public.squad_players sp where sp.room_id = p_room_id and sp.team_id = rt.team_id) as squad_count,
      coalesce((select sum(sp.price) from public.squad_players sp where sp.room_id = p_room_id and sp.team_id = rt.team_id), 0) as total_spent,
      coalesce((
        select sum(val) / 5.0 from (
          select coalesce(p.rating, 50)::numeric as val
          from public.squad_players sp
          join public.players p on p.id = sp.player_id
          where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role in ('BAT','WK','AR')
          order by coalesce(p.rating, 50) desc limit 5
        ) b
      ), 0) as batting_raw,
      coalesce((
        select sum(val) / 5.0 from (
          select coalesce(p.rating, 50)::numeric as val
          from public.squad_players sp
          join public.players p on p.id = sp.player_id
          where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role in ('BOWL','AR')
          order by coalesce(p.rating, 50) desc limit 5
        ) bw
      ), 0) as bowling_raw,
      -- REAL recent form from Cricsheet 2025/2026 recentFormIndex ONLY (never copies rating)
      coalesce((
        select sum(val) / 11.0 from (
          select case
            when p.stats is not null and (p.stats->>'recentFormIndex') is not null
              then (p.stats->>'recentFormIndex')::numeric
            else 50.0
          end as val
          from public.squad_players sp
          join public.players p on p.id = sp.player_id
          where sp.room_id = p_room_id and sp.team_id = rt.team_id
          order by case
            when p.stats is not null and (p.stats->>'recentFormIndex') is not null
              then (p.stats->>'recentFormIndex')::numeric
            else 50.0
          end desc limit 11
        ) rf
      ), 0) as form_raw,
      (
        select count(*)::integer
        from public.squad_players sp
        join public.players p on p.id = sp.player_id
        where sp.room_id = p_room_id and sp.team_id = rt.team_id
          and p.stats is not null and (p.stats->>'recentFormIndex') is not null
      ) as recent_data_count,
      (
        least((select count(*) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role = 'WK'), 2) +
        least((select count(*) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role = 'BAT'), 5) +
        least((select count(*) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role = 'AR'), 3) +
        least((select count(*) from public.squad_players sp join public.players p on p.id = sp.player_id where sp.room_id = p_room_id and sp.team_id = rt.team_id and p.role = 'BOWL'), 6)
      )::numeric / 16.0 * 100.0 as balance_raw,
      coalesce((
        select sum(val) / 7.0 from (
          select coalesce(p.rating, 50)::numeric as val
          from public.squad_players sp
          join public.players p on p.id = sp.player_id
          where sp.room_id = p_room_id and sp.team_id = rt.team_id
          order by coalesce(p.rating, 50) desc offset 11 limit 7
        ) d
      ), 0) as depth_raw,
      coalesce((
        select avg(coalesce(p.rating, 50)::numeric)
        from public.squad_players sp
        join public.players p on p.id = sp.player_id
        where sp.room_id = p_room_id and sp.team_id = rt.team_id
      ), 0) as avg_ability,
      coalesce((
        select round(avg(coalesce(p.confidence, case when p.rating is null then 0 else 1 end)) * 100)::integer
        from public.squad_players sp
        join public.players p on p.id = sp.player_id
        where sp.room_id = p_room_id and sp.team_id = rt.team_id
      ), 0) as confidence_pct
    from public.room_teams rt
    where rt.room_id = p_room_id
  ),
  scored as (
    select
      team_id,
      purse,
      squad_count,
      confidence_pct,
      recent_data_count,
      round(batting_raw)::integer as batting,
      round(bowling_raw)::integer as bowling,
      round(form_raw)::integer as recent_form,
      round(balance_raw)::integer as balance,
      round(depth_raw)::integer as depth,
      case
        when squad_count = 0 then 0
        else least(100, greatest(0, round(
          50.0 + ((greatest(30.0, avg_ability * 5.0) - (total_spent::numeric / squad_count)) / greatest(30.0, avg_ability * 5.0)) * 50.0
        )))::integer
      end as value_score,
      round((
        batting_raw * 0.20 +
        bowling_raw * 0.20 +
        form_raw * 0.20 +
        balance_raw * 0.25 +
        depth_raw * 0.10 +
        (case
          when squad_count = 0 then 0
          else least(100, greatest(0, 50.0 + ((greatest(30.0, avg_ability * 5.0) - (total_spent::numeric / squad_count)) / greatest(30.0, avg_ability * 5.0)) * 50.0))
        end) * 0.05
      )::numeric, 1) as score
    from team_stats
  )
  insert into public.room_results (
    room_id, team_id, score, batting, bowling, recent_form, balance, depth, value_score,
    confidence, squad_count, purse, rank_order, explanation
  )
  select
    p_room_id,
    team_id,
    score,
    batting,
    bowling,
    recent_form,
    balance,
    depth,
    value_score,
    confidence_pct,
    squad_count,
    purse,
    row_number() over (order by score desc, confidence_pct desc, balance desc, purse desc, team_id asc),
    jsonb_build_array(
      'Batting ' || batting || ' (20% weight)',
      'Bowling ' || bowling || ' (20% weight)',
      'Recent form ' || recent_form || ' (20% weight, ' || recent_data_count || '/' || squad_count || ' with 2025/26 match data)',
      'Balance ' || balance || ' (25% weight)',
      'Depth ' || depth || ' (10% weight)',
      'Value ' || value_score || ' (5% weight)',
      'Data confidence ' || confidence_pct || '% (missing stats use neutral prior 50, not 0)'
    )
  from scored;
end;
$$;

-- ============================================================================
-- 6. UPDATE GET_ROOM_STATE: EXPOSE isRetained, stats & EXCLUDE RETAINED FROM SIGNING AWARDS
-- ============================================================================
create or replace function public.get_room_state(p_code text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_player jsonb;
  v_teams jsonb;
  v_results jsonb;
  v_awards jsonb;
  v_mine text;
  v_next integer := 0;
  v_best_squad jsonb;
  v_best_bat jsonb;
  v_best_bowl jsonb;
  v_best_bal jsonb;
  v_costliest jsonb;
  v_bargain jsonb;
begin
  if v_uid is null then
    return jsonb_build_object('error', 'Authentication required');
  end if;

  select * into v_room from public.rooms where code = trim(p_code);
  if not found then
    return jsonb_build_object('error', 'No room found with that code.');
  end if;

  if not public.is_room_member(v_room.id) and v_room.status <> 'waiting' then
    return jsonb_build_object('error', 'Not authorized to view this room');
  end if;

  select team_id into v_mine from public.room_teams
  where room_id = v_room.id and owner_id = v_uid;

  if v_room.status = 'live' and v_room.current_lot < coalesce(array_length(v_room.player_ids, 1), 0) then
    select jsonb_build_object(
      'id', p.id, 'name', p.name, 'role', p.role, 'overseas', p.overseas,
      'nationality', p.nationality, 'capped', p.capped,
      'base', p.base_price, 'rating', p.rating, 'confidence', p.confidence,
      'stats', p.stats, 'verified', p.verified, 'photoUrl', p.photo_url
    ) into v_player
    from public.players p
    where p.id = v_room.player_ids[v_room.current_lot + 1];

    if v_player is not null then
      v_next := public.next_bid_amount_custom(
        v_room.leader_team, v_room.current_bid, (v_player->>'base')::integer,
        v_room.inc_under_100, v_room.inc_under_200, v_room.inc_under_500, v_room.inc_over_500
      );
    end if;
  end if;

  select jsonb_agg(
    jsonb_build_object(
      'id', rt.team_id, 'purse', rt.purse, 'taken', (rt.owner_id is not null), 'isMine', (rt.owner_id = v_uid),
      'squad', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', p.id, 'name', p.name, 'role', p.role, 'overseas', p.overseas,
            'nationality', p.nationality, 'base', p.base_price, 'rating', p.rating,
            'confidence', p.confidence, 'price', sp.price, 'isRetained', sp.is_retained
          ) order by sp.is_retained desc, sp.sold_at asc, p.name asc
        )
        from public.squad_players sp
        join public.players p on p.id = sp.player_id
        where sp.room_id = v_room.id and sp.team_id = rt.team_id
      ), '[]'::jsonb)
    ) order by rt.team_id
  ) into v_teams
  from public.room_teams rt
  where rt.room_id = v_room.id;

  if v_room.status = 'done' then
    select jsonb_agg(
      jsonb_build_object(
        'id', rr.team_id, 'score', rr.score, 'batting', rr.batting, 'bowling', rr.bowling,
        'recentForm', rr.recent_form, 'balance', rr.balance, 'depth', rr.depth, 'value', rr.value_score,
        'confidence', rr.confidence, 'squadCount', rr.squad_count, 'purse', rr.purse,
        'explanation', rr.explanation
      ) order by rr.rank_order asc
    ) into v_results
    from public.room_results rr
    where rr.room_id = v_room.id;

    select jsonb_build_object('key','bestSquad','title','Best Squad','teamId',team_id,'detail','Score ' || score || ' pts')
    into v_best_squad from public.room_results where room_id = v_room.id order by rank_order asc limit 1;

    select jsonb_build_object('key','bestBatting','title','Best Batting','teamId',team_id,'detail','Batting ' || batting)
    into v_best_bat from public.room_results where room_id = v_room.id order by batting desc, score desc, team_id asc limit 1;

    select jsonb_build_object('key','bestBowling','title','Best Bowling','teamId',team_id,'detail','Bowling ' || bowling)
    into v_best_bowl from public.room_results where room_id = v_room.id order by bowling desc, score desc, team_id asc limit 1;

    select jsonb_build_object('key','bestBalance','title','Best Balance','teamId',team_id,'detail','Balance ' || balance)
    into v_best_bal from public.room_results where room_id = v_room.id order by balance desc, score desc, team_id asc limit 1;

    -- Auction signing awards exclude retained/traded players!
    select jsonb_build_object('key','costliestSigning','title','Costliest Signing','teamId',sp.team_id,'playerName',p.name,'detail',p.name || ' for ₹' || sp.price || 'L')
    into v_costliest from public.squad_players sp join public.players p on p.id = sp.player_id
    where sp.room_id = v_room.id and sp.is_retained = false
    order by sp.price desc, p.name asc limit 1;

    select jsonb_build_object('key','biggestBargain','title','Biggest Bargain','teamId',sp.team_id,'playerName',p.name,'detail',p.name || ' at ₹' || sp.price || 'L (rating ' || p.rating || ')')
    into v_bargain from public.squad_players sp join public.players p on p.id = sp.player_id
    where sp.room_id = v_room.id and sp.is_retained = false and p.rating is not null
    order by (greatest(p.base_price, p.rating * 6) - sp.price) desc, sp.price asc, p.name asc limit 1;

    v_awards := jsonb_build_array(
      coalesce(v_best_squad, jsonb_build_object('key','bestSquad','title','Best Squad','teamId',null,'detail','No teams')),
      coalesce(v_best_bat, jsonb_build_object('key','bestBatting','title','Best Batting','teamId',null,'detail','No teams')),
      coalesce(v_best_bowl, jsonb_build_object('key','bestBowling','title','Best Bowling','teamId',null,'detail','No teams')),
      coalesce(v_best_bal, jsonb_build_object('key','bestBalance','title','Best Balance','teamId',null,'detail','No teams')),
      coalesce(v_bargain, jsonb_build_object('key','biggestBargain','title','Biggest Bargain','teamId',null,'detail','Requires rated auction buys')),
      coalesce(v_costliest, jsonb_build_object('key','costliestSigning','title','Costliest Signing','teamId',null,'detail','No auction buys yet'))
    );
  end if;

  return jsonb_build_object(
    'error', null,
    'code', v_room.code,
    'mode', v_room.mode,
    'isPrivate', v_room.is_private,
    'hostName', v_room.host_name,
    'status', v_room.status,
    'isHost', (v_room.host_id = v_uid),
    'mine', v_mine,
    'rules', jsonb_build_object(
      'purse', v_room.purse_limit,
      'minSquad', v_room.min_squad,
      'maxSquad', v_room.max_squad,
      'maxOverseas', v_room.max_overseas,
      'retentions', v_room.retentions,
      'minBase', v_room.min_base,
      'timer', v_room.timer_ms,
      'extend', v_room.extend_ms,
      'increments', jsonb_build_object(
        'under100', v_room.inc_under_100,
        'under200', v_room.inc_under_200,
        'under500', v_room.inc_under_500,
        'over500', v_room.inc_over_500
      ),
      'isCustom', v_room.is_custom_rules,
      'label', v_room.rules_label
    ),
    'lot', v_room.current_lot,
    'total', coalesce(array_length(v_room.player_ids, 1), 0),
    'player', v_player,
    'bid', v_room.current_bid,
    'leader', v_room.leader_team,
    'next', v_next,
    'lotEndsAt', v_room.lot_ends_at,
    'serverNow', now(),
    'last', v_room.last_event,
    'teams', coalesce(v_teams, '[]'::jsonb),
    'results', v_results,
    'awards', v_awards
  );
end;
$$;
