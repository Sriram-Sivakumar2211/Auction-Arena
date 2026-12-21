import test from "node:test";
import assert from "node:assert";
import { readFileSync } from "node:fs";
import {
  newRoom,
  placeBid,
  closeLot,
  nextBid,
  listPublicRooms,
  findQuickPlayRoom,
  validateJoin,
  reconcileHost,
  shouldRemoveRoom,
  validateIpl2027Dataset,
  validateMegaRules,
  ratePlayersByRole,
  rankTeams,
  computeAwards,
  DEFAULT_SCORE_WEIGHTS,
  LOBBY_TIMINGS,
  type Player,
  type Team,
} from "./engine";

// PHASE 1 TESTS
test("bid, reject stale bid, sell, deduct purse", () => {
  const r = newRoom("1", "h");
  r.status = "live";
  r.endsAt = 10000;
  const base = nextBid(r);
  assert.equal(placeBid(r, "CSK", base, 0), null);
  assert.ok(placeBid(r, "MI", base, 0));
  closeLot(r, 0);
  assert.equal(r.teams[0].purse, 12000 - base);
});

test("rooms default to private and listPublicRooms only returns open public waiting rooms", () => {
  const priv = newRoom("100001", "h1");
  assert.equal(priv.isPublic, false);

  const pub1 = newRoom("100002", "h2", { isPublic: true, mode: "mega", hostName: "Alice", now: 100 });
  pub1.teams[0].owner = "h2";
  pub1.teams[1].owner = "p2";

  const pub2 = newRoom("100003", "h3", { isPublic: true, mode: "ipl2027", hostName: "Bob", now: 50 });
  pub2.teams[0].owner = "h3";

  const livePub = newRoom("100004", "h4", { isPublic: true, mode: "mega", now: 10 });
  livePub.status = "live";

  const fullPub = newRoom("100005", "h5", { isPublic: true, mode: "mega", now: 20 });
  fullPub.teams.forEach((t, i) => { t.owner = `u${i}`; });

  const listed = listPublicRooms([priv, pub1, pub2, livePub, fullPub]);
  assert.equal(listed.length, 2);
  assert.equal(listed[0].code, "100002");
  assert.equal(listed[0].free, 8);
  assert.equal(listed[0].hostName, "Alice");
  assert.equal(listed[1].code, "100003");
  assert.equal(listed[1].mode, "ipl2027");
});

test("Quick Play picks fullest suitable public room matching mode, or null", () => {
  const rSmall = newRoom("200001", "h1", { isPublic: true, mode: "mega", now: 10 });
  rSmall.teams[0].owner = "h1";

  const rFull = newRoom("200002", "h2", { isPublic: true, mode: "mega", now: 20 });
  rFull.teams[0].owner = "h2";
  rFull.teams[1].owner = "p2";
  rFull.teams[2].owner = "p3";

  const rOtherMode = newRoom("200003", "h3", { isPublic: true, mode: "ipl2027", now: 5 });
  rOtherMode.teams.slice(0, 5).forEach((t, i) => { t.owner = `x${i}`; });

  assert.equal(findQuickPlayRoom([rSmall, rFull, rOtherMode], "mega")?.code, "200002");
  assert.equal(findQuickPlayRoom([rSmall, rFull, rOtherMode], "ipl2027")?.code, "200003");
  assert.equal(findQuickPlayRoom([], "mega"), null);
});

test("validateJoin returns clear messages and allows rejoin", () => {
  assert.match(validateJoin(undefined, "u1") ?? "", /No room found/i);

  const r = newRoom("300001", "h1");
  r.teams.forEach((t, i) => { t.owner = `u${i}`; });
  assert.match(validateJoin(r, "outsider") ?? "", /full/i);
  assert.equal(validateJoin(r, "u0"), null);

  r.status = "live";
  assert.match(validateJoin(r, "outsider") ?? "", /already started/i);
  assert.equal(validateJoin(r, "u3"), null);

  r.status = "done";
  assert.match(validateJoin(r, "outsider") ?? "", /ended/i);
});

test("reconcileHost transfers host after grace window and shouldRemoveRoom cleans abandoned rooms", () => {
  const r = newRoom("400001", "host1", { isPublic: true, now: 0 });
  r.teams[0].owner = "host1";
  r.teams[5].owner = "player2";

  const first = reconcileHost(r, new Set(["player2"]), 1000, 10_000);
  assert.equal(first.changed, true);
  assert.equal(r.host, "host1");

  const back = reconcileHost(r, new Set(["host1", "player2"]), 5000, 10_000);
  assert.equal(back.changed, true);
  assert.equal(r.hostDisconnectedAt, undefined);

  reconcileHost(r, new Set(["player2"]), 20_000, 10_000);
  const transferred = reconcileHost(r, new Set(["player2"]), 31_000, 10_000);
  assert.equal(transferred.transferredTo, "player2");
  assert.equal(r.host, "player2");

  r.lastActivityAt = 0;
  assert.equal(shouldRemoveRoom(r, 1, LOBBY_TIMINGS.emptyWaitingRemoveMs + 1), false);
  assert.equal(shouldRemoveRoom(r, 0, LOBBY_TIMINGS.emptyWaitingRemoveMs + 1), true);
});

// PHASE 2 TESTS: IPL 2027 DATA VALIDATION (COMPLETE RETAINED SQUADS + FULL POOL)
test("validateIpl2027Dataset accepts complete data/ipl2027.json and rejects forbidden post-auction fields", () => {
  const raw = JSON.parse(readFileSync("data/ipl2027.json", "utf8"));
  const res = validateIpl2027Dataset(raw);
  assert.equal(res.error, null);
  assert.ok(res.data);
  assert.equal(res.data.partial, false);
  assert.equal(res.data.teams.length, 10);
  assert.equal(res.data.pool.length, 295);
  const totalRetained = res.data.teams.reduce((s, t) => s + t.retainedPlayers.length, 0);
  assert.equal(totalRetained, 181);
  // Some pool players have real Cricsheet ratings; unplayed players remain null (never invented)
  assert.ok(res.data.pool.some(p => p.rating !== null && typeof p.stats?.recentFormIndex === "number"));
  assert.ok(res.data.pool.some(p => p.rating === null && p.confidence === 0));

  // Starting an IPL 2027 room pre-loads retained squads & exact pre-auction purses
  const r = newRoom("500001", "h1", { mode: "ipl2027", ipl2027Data: res.data });
  const csk = r.teams.find(t => t.id === "CSK")!;
  const gt = r.teams.find(t => t.id === "GT")!;
  assert.equal(csk.purse, 3405);
  assert.equal(csk.squad.length, 18); // CSK starts with 18 retained players
  assert.equal(csk.squad.filter(p => p.overseas).length, 5);
  assert.ok(csk.squad.every(p => p.retained === true));
  assert.equal(gt.purse, 905);
  assert.equal(gt.squad.length, 22);
  assert.equal(r.rules.isCustom, false);

  // Reject leaked post-auction fields
  const tampered = structuredClone(raw);
  tampered.pool[0].winningBid = 2800;
  assert.match(validateIpl2027Dataset(tampered).error ?? "", /winningBid/i);

  const badPurse = structuredClone(raw);
  badPurse.teams[0].startingPurseL = 99999;
  assert.match(validateIpl2027Dataset(badPurse).error ?? "", /purse math/i);
});

// PHASE 3 TESTS: MEGA AUCTION CUSTOM RULES
test("validateMegaRules enforces bounds and custom rules govern bidding separately from IPL 2027", () => {
  assert.match(validateMegaRules({ minSquad: 20, maxSquad: 10 }).error ?? "", /exceed/i);
  assert.match(validateMegaRules({ maxOverseas: 30, maxSquad: 25 }).error ?? "", /Overseas/i);
  assert.match(validateMegaRules({ timerSec: 2 }).error ?? "", /timer/i);
  assert.match(validateMegaRules({ increments: { under100: 0 } }).error ?? "", /increment/i);

  const valid = validateMegaRules({
    purse: 8000,
    minSquad: 2,
    maxSquad: 4,
    maxOverseas: 1,
    retentions: 2,
    timerSec: 20,
    extendSec: 8,
    increments: { under100: 15, under200: 25, under500: 50, over500: 100 },
  });
  assert.equal(valid.error, null);
  assert.ok(valid.rules?.isCustom);
  assert.match(valid.rules?.label ?? "", /not official IPL rules/i);

  const r = newRoom("600001", "h1", {
    mode: "mega",
    megaRules: {
      purse: 8000,
      minSquad: 1,
      maxSquad: 2,
      maxOverseas: 1,
      timerSec: 20,
      extendSec: 8,
      increments: { under100: 15, under200: 25, under500: 50, over500: 100 },
    },
  });
  r.status = "live";
  r.endsAt = 5000;
  r.pool = [{ id: 1, name: "Test Batter", role: "BAT", overseas: false, base: 50, rating: 70 }];
  assert.equal(placeBid(r, "CSK", 50, 1000), null);
  assert.equal(nextBid(r), 65); // custom <100 increment of 15
  assert.equal(placeBid(r, "MI", 65, 2000), null);
  assert.equal(r.endsAt, 10000); // custom 8s extend from 2000
});

// PHASE 4 TESTS: ROLE-RELATIVE RATING, CONFIDENCE, RANKING & AWARDS
test("ratePlayersByRole shrinks small samples and keeps missing data neutral with lower confidence", () => {
  const players: Player[] = [
    { id: 1, name: "Veteran Star", role: "BAT", overseas: false, base: 200, rating: null, stats: { matches: 50, recentMatches: 14, battingIndex: 85, recentFormIndex: 90 } },
    { id: 2, name: "Rookie Hot", role: "BAT", overseas: false, base: 30, rating: null, stats: { matches: 2, recentMatches: 2, battingIndex: 85, recentFormIndex: 90 } },
    { id: 3, name: "Struggling Vet", role: "BAT", overseas: false, base: 50, rating: null, stats: { matches: 40, recentMatches: 12, battingIndex: 35, recentFormIndex: 30 } },
    { id: 4, name: "No Stats Player", role: "BAT", overseas: false, base: 30, rating: null },
  ];
  const rated = ratePlayersByRole(players);
  const vet = rated.find(p => p.id === 1)!;
  const rookie = rated.find(p => p.id === 2)!;
  const noStats = rated.find(p => p.id === 4)!;

  assert.ok((vet.rating ?? 0) > (rookie.rating ?? 0)); // small sample shrunk toward 50
  assert.ok((vet.confidence ?? 0) > (rookie.confidence ?? 0));
  assert.equal(noStats.rating, 50); // neutral prior, NOT zero
  assert.equal(noStats.confidence, 0);
});

test("rankTeams uses configurable weights, explains every score, breaks ties deterministically, and computes awards", () => {
  assert.equal(
    DEFAULT_SCORE_WEIGHTS.batting +
      DEFAULT_SCORE_WEIGHTS.bowling +
      DEFAULT_SCORE_WEIGHTS.recentForm +
      DEFAULT_SCORE_WEIGHTS.balance +
      DEFAULT_SCORE_WEIGHTS.depth +
      DEFAULT_SCORE_WEIGHTS.value,
    100
  );

  const teams: Team[] = [
    {
      id: "MI",
      purse: 5000,
      squad: [
        { id: 10, name: "Ace Bat", role: "BAT", overseas: false, base: 100, rating: 90, confidence: 1, price: 200 },
        { id: 11, name: "Ace Bowl", role: "BOWL", overseas: true, base: 100, rating: 88, confidence: 1, price: 900 },
      ],
    },
    {
      id: "CSK",
      purse: 5000,
      squad: [
        { id: 20, name: "Steady Bat", role: "BAT", overseas: false, base: 100, rating: 90, confidence: 1, price: 200 },
        { id: 21, name: "Steady Bowl", role: "BOWL", overseas: true, base: 100, rating: 88, confidence: 1, price: 900 },
      ],
    },
  ];

  const ranked = rankTeams(teams);
  assert.equal(ranked.length, 2);
  // Exact tie broken deterministically by team ID ascending (CSK before MI)
  assert.equal(ranked[0].id, "CSK");
  assert.equal(ranked[1].id, "MI");
  assert.ok(ranked[0].explanation.length >= 7);

  const awards = computeAwards(teams, ranked);
  assert.equal(awards.length, 6);
  assert.equal(awards.find(a => a.key === "bestSquad")?.teamId, "CSK");
  assert.equal(awards.find(a => a.key === "costliestSigning")?.playerName, "Ace Bowl");
  assert.equal(awards.find(a => a.key === "biggestBargain")?.playerName, "Ace Bat");
});

test("recentForm uses real recentFormIndex independently from overall rating", () => {
  const hotForm: Team[] = [
    {
      id: "CSK",
      purse: 3000,
      squad: [
        { id: 1, name: "Hot Form", role: "BAT", overseas: false, base: 100, rating: 50, confidence: 0.9, price: 200, stats: { recentFormIndex: 92 } },
      ],
    },
    {
      id: "MI",
      purse: 3000,
      squad: [
        { id: 2, name: "Cold Form", role: "BAT", overseas: false, base: 100, rating: 50, confidence: 0.9, price: 200, stats: { recentFormIndex: 25 } },
      ],
    },
  ];
  const ranked = rankTeams(hotForm);
  assert.ok(ranked.find(t => t.id === "CSK")!.recentForm > ranked.find(t => t.id === "MI")!.recentForm);
});
