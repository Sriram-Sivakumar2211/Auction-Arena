export type Role = "BAT" | "BOWL" | "AR" | "WK";
export type Mode = "ipl2027" | "mega";

export type PlayerStats = {
  matches?: number;
  recentMatches?: number;
  battingIndex?: number;      // e.g. runs/strike-rate composite when verified
  bowlingIndex?: number;      // e.g. wickets/economy composite when verified
  recentFormIndex?: number;   // 0-100 index from recent matches when verified
  source?: string;
  updatedAt?: string;
};

export type Player = {
  id: number;
  name: string;
  role: Role;
  overseas: boolean;
  base: number;
  nationality?: string;
  capped?: boolean | null;
  setNumber?: number | null;
  rating: number | null;      // null when no verified stats exist (never invent!)
  confidence?: number;        // 0..1 data confidence
  stats?: PlayerStats;
};

export type SignedPlayer = Player & { price: number; retained?: boolean };

export type Team = {
  id: string;
  owner?: string;
  purse: number;
  squad: SignedPlayer[];
};

export type BidIncrements = {
  under100: number;
  under200: number;
  under500: number;
  over500: number;
};

export type AuctionRules = {
  purse: number;
  minSquad: number;
  maxSquad: number;
  maxOverseas: number;
  retentions: number;
  minBase: number;
  timer: number;      // ms
  extend: number;     // ms
  increments: BidIncrements;
  isCustom: boolean;
  label: string;
};

export type MegaRulesInput = {
  purse?: number;
  minSquad?: number;
  maxSquad?: number;
  maxOverseas?: number;
  retentions?: number;
  minBase?: number;
  timerSec?: number;
  extendSec?: number;
  increments?: Partial<BidIncrements>;
};

export type Ipl2027TeamData = {
  id: string;
  totalPurseL: number;
  retainedSpentL: number;
  startingPurseL: number;
  purseAdjustmentL?: number;
  retainedCount: number;
  retainedPlayers: {
    id?: number;
    name: string;
    role: Role;
    overseas: boolean;
    nationality: string;
    capped?: boolean | null;
    retentionPriceL: number;
    acquisitionType?: "retained" | "traded";
    rating?: number | null;
    confidence?: number;
    stats?: PlayerStats;
  }[];
};

export type Ipl2027Dataset = {
  schemaVersion: number;
  season: number;
  mode: "ipl2027";
  sourceUrls: string[];
  fetchedAt: string;
  partial: boolean;
  missingSections: string[];
  rules: {
    totalPurseL: number;
    minSquad: number;
    maxSquad: number;
    maxOverseas: number;
    minBase: number;
  };
  teams: Ipl2027TeamData[];
  pool: Player[];
};

export type Room = {
  code: string;
  host: string;
  hostName: string;
  mode: Mode;
  isPublic: boolean;
  rules: AuctionRules;
  dataMeta?: { sourceUrls: string[]; fetchedAt: string; partial: boolean; missingSections: string[] };
  status: "waiting" | "live" | "done";
  teams: Team[];
  pool: Player[];
  lot: number;
  bid: number;
  leader?: string;
  endsAt: number;
  createdAt: number;
  lastActivityAt: number;
  hostDisconnectedAt?: number;
};

export type PublicRoomSummary = {
  code: string;
  mode: Mode;
  hostName: string;
  free: number;
  taken: number;
  total: number;
  isCustom: boolean;
  createdAt: number;
};

export type NewRoomOptions = {
  mode?: Mode;
  isPublic?: boolean;
  hostName?: string;
  megaRules?: MegaRulesInput;
  ipl2027Data?: Ipl2027Dataset;
  now?: number;
};

export type ScoreWeights = {
  batting: number;
  bowling: number;
  recentForm: number;
  balance: number;
  depth: number;
  value: number;
};

export type RankedTeam = {
  id: string;
  score: number;
  batting: number;
  bowling: number;
  recentForm: number;
  balance: number;
  depth: number;
  value: number;
  confidence: number;
  purse: number;
  squadCount: number;
  explanation: string[];
};

export type AwardEntry = {
  key: string;
  title: string;
  teamId: string | null;
  playerName?: string;
  detail: string;
};

export const IDS = ["CSK", "DC", "GT", "KKR", "LSG", "MI", "PBKS", "RR", "RCB", "SRH"] as const;
const VALID_ROLES = new Set<Role>(["BAT", "BOWL", "AR", "WK"]);
const FORBIDDEN_POST_AUCTION_KEYS = ["winningBid", "winningBidDisplay", "soldTeam", "rtmUsed", "playersBought", "purseRemaining"];

export const DEFAULT_INCREMENTS: BidIncrements = {
  under100: 5,
  under200: 10,
  under500: 20,
  over500: 25,
};

export const DEFAULT_MEGA_RULES: AuctionRules = {
  purse: 12000,
  minSquad: 18,
  maxSquad: 25,
  maxOverseas: 8,
  retentions: 0,
  minBase: 30,
  timer: 15000,
  extend: 5000,
  increments: { ...DEFAULT_INCREMENTS },
  isCustom: true,
  label: "Custom rules (not official IPL rules)",
};

// Backwards-compatible alias for existing callers/tests
export const RULES = {
  purse: DEFAULT_MEGA_RULES.purse,
  minSquad: DEFAULT_MEGA_RULES.minSquad,
  maxSquad: DEFAULT_MEGA_RULES.maxSquad,
  maxOverseas: DEFAULT_MEGA_RULES.maxOverseas,
  minBase: DEFAULT_MEGA_RULES.minBase,
  timer: DEFAULT_MEGA_RULES.timer,
  extend: DEFAULT_MEGA_RULES.extend,
};

export const DEFAULT_SCORE_WEIGHTS: ScoreWeights = {
  batting: 20,
  bowling: 20,
  recentForm: 20,
  balance: 25,
  depth: 10,
  value: 5,
};

export const LOBBY_TIMINGS = {
  hostTransferMs: 10_000,
  emptyWaitingRemoveMs: 60_000,
  abandonedRemoveMs: 15 * 60_000,
  doneRemoveMs: 120_000,
};

const ROLES: Role[] = ["BAT", "BOWL", "AR", "BOWL", "BAT", "WK"];

export function sanitizeDisplayName(raw: unknown, fallback = "Host"): string {
  const cleaned = String(raw ?? "")
    .replace(/[\u0000-\u001F\u007F]/g, "")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, 24);
  return cleaned || fallback;
}

export function normalizeMode(raw: unknown): Mode {
  return raw === "ipl2027" ? "ipl2027" : "mega";
}

// ============================================================================
// PHASE 2: IPL 2027 PRE-AUCTION DATA VALIDATION
// ============================================================================
function hasForbiddenKeys(obj: unknown, seen = new Set<object>()): string | null {
  if (!obj || typeof obj !== "object") return null;
  if (seen.has(obj as object)) return null;
  seen.add(obj as object);
  if (Array.isArray(obj)) {
    for (const item of obj) {
      const hit = hasForbiddenKeys(item, seen);
      if (hit) return hit;
    }
    return null;
  }
  for (const [k, v] of Object.entries(obj as Record<string, unknown>)) {
    if (FORBIDDEN_POST_AUCTION_KEYS.includes(k)) return k;
    const hit = hasForbiddenKeys(v, seen);
    if (hit) return hit;
  }
  return null;
}

export function validateIpl2027Dataset(raw: unknown): { data: Ipl2027Dataset | null; error: string | null } {
  if (!raw || typeof raw !== "object") return { data: null, error: "Dataset must be a JSON object." };
  const forbidden = hasForbiddenKeys(raw);
  if (forbidden) {
    return { data: null, error: `Pre-auction dataset must not include post-auction field "${forbidden}".` };
  }

  const d = raw as Record<string, unknown>;
  if (d.schemaVersion !== 1 || d.season !== 2027 || d.mode !== "ipl2027") {
    return { data: null, error: "Invalid IPL 2027 dataset header (schemaVersion/season/mode)." };
  }
  if (!Array.isArray(d.sourceUrls) || d.sourceUrls.length === 0 || !d.sourceUrls.every(u => typeof u === "string" && u.startsWith("https://"))) {
    return { data: null, error: "Dataset must include official https:// sourceUrls." };
  }
  if (typeof d.fetchedAt !== "string" || !/^\d{4}-\d{2}-\d{2}/.test(d.fetchedAt)) {
    return { data: null, error: "Dataset must include an ISO fetchedAt date." };
  }
  if (!Array.isArray(d.teams) || d.teams.length !== 10) {
    return { data: null, error: "Dataset must contain exactly 10 franchises." };
  }

  const teamIdsSeen = new Set<string>();
  for (const t of d.teams as Ipl2027TeamData[]) {
    if (!t || typeof t.id !== "string" || !(IDS as readonly string[]).includes(t.id)) {
      return { data: null, error: `Invalid franchise ID in dataset: ${String(t?.id)}.` };
    }
    if (teamIdsSeen.has(t.id)) {
      return { data: null, error: `Duplicate franchise ID in dataset: ${t.id}.` };
    }
    teamIdsSeen.add(t.id);
    if (!Number.isInteger(t.totalPurseL) || t.totalPurseL <= 0 ||
        !Number.isInteger(t.retainedSpentL) || t.retainedSpentL < 0 ||
        !Number.isInteger(t.startingPurseL) || t.startingPurseL < 0 ||
        t.totalPurseL - t.retainedSpentL !== t.startingPurseL) {
      return { data: null, error: `Invalid purse math for franchise ${t.id}.` };
    }
    if (!Array.isArray(t.retainedPlayers)) {
      return { data: null, error: `retainedPlayers must be an array for franchise ${t.id}.` };
    }
    if (t.retainedPlayers.length > 0 && t.retainedPlayers.length !== t.retainedCount) {
      return { data: null, error: `Retained player count mismatch for franchise ${t.id}.` };
    }
    for (const rp of t.retainedPlayers) {
      if (!rp.name || !VALID_ROLES.has(rp.role) || typeof rp.overseas !== "boolean" ||
          typeof rp.nationality !== "string" || !Number.isInteger(rp.retentionPriceL) || rp.retentionPriceL < 0) {
        return { data: null, error: `Invalid retained player entry in ${t.id}.` };
      }
      if (rp.rating !== undefined && rp.rating !== null && (typeof rp.rating !== "number" || !Number.isFinite(rp.rating) || rp.rating < 0 || rp.rating > 100)) {
        return { data: null, error: `Invalid retained player rating in ${t.id} (${rp.name}).` };
      }
    }
  }

  if (!Array.isArray(d.pool) || d.pool.length === 0) {
    return { data: null, error: "Dataset pool must be a non-empty array." };
  }
  const poolIds = new Set<number>();
  for (const p of d.pool as Player[]) {
    if (!p || !Number.isInteger(p.id) || poolIds.has(p.id)) {
      return { data: null, error: `Invalid or duplicate player ID in pool: ${String(p?.id)}.` };
    }
    poolIds.add(p.id);
    if (!p.name || typeof p.name !== "string" || !VALID_ROLES.has(p.role) || typeof p.overseas !== "boolean") {
      return { data: null, error: `Invalid player metadata for ID ${p.id}.` };
    }
    if (!Number.isInteger(p.base) || p.base <= 0) {
      return { data: null, error: `Invalid base price for ${p.name}.` };
    }
    if (p.rating !== null && (typeof p.rating !== "number" || !Number.isFinite(p.rating) || p.rating < 0 || p.rating > 100)) {
      return { data: null, error: `Invalid rating for ${p.name}.` };
    }
  }

  return { data: raw as Ipl2027Dataset, error: null };
}

// ============================================================================
// PHASE 3: MEGA AUCTION CUSTOM RULES (SEPARATE FROM IPL 2027)
// ============================================================================
function isIntInRange(v: unknown, min: number, max: number): v is number {
  return typeof v === "number" && Number.isInteger(v) && v >= min && v <= max;
}

export function validateMegaRules(raw?: MegaRulesInput | null): { rules: AuctionRules | null; error: string | null } {
  if (!raw || typeof raw !== "object") {
    return { rules: { ...DEFAULT_MEGA_RULES, increments: { ...DEFAULT_INCREMENTS } }, error: null };
  }

  const purse = raw.purse ?? DEFAULT_MEGA_RULES.purse;
  const minSquad = raw.minSquad ?? DEFAULT_MEGA_RULES.minSquad;
  const maxSquad = raw.maxSquad ?? DEFAULT_MEGA_RULES.maxSquad;
  const maxOverseas = raw.maxOverseas ?? DEFAULT_MEGA_RULES.maxOverseas;
  const retentions = raw.retentions ?? DEFAULT_MEGA_RULES.retentions;
  const minBase = raw.minBase ?? DEFAULT_MEGA_RULES.minBase;
  const timerSec = raw.timerSec ?? DEFAULT_MEGA_RULES.timer / 1000;
  const extendSec = raw.extendSec ?? DEFAULT_MEGA_RULES.extend / 1000;
  const inc: BidIncrements = {
    under100: raw.increments?.under100 ?? DEFAULT_INCREMENTS.under100,
    under200: raw.increments?.under200 ?? DEFAULT_INCREMENTS.under200,
    under500: raw.increments?.under500 ?? DEFAULT_INCREMENTS.under500,
    over500: raw.increments?.over500 ?? DEFAULT_INCREMENTS.over500,
  };

  if (!isIntInRange(purse, 1000, 50000)) return { rules: null, error: "Purse must be an integer between ₹1,000L and ₹50,000L." };
  if (!isIntInRange(minSquad, 1, 30)) return { rules: null, error: "Minimum squad size must be between 1 and 30." };
  if (!isIntInRange(maxSquad, 2, 35)) return { rules: null, error: "Maximum squad size must be between 2 and 35." };
  if (minSquad > maxSquad) return { rules: null, error: "Minimum squad size cannot exceed maximum squad size." };
  if (!isIntInRange(maxOverseas, 0, maxSquad)) return { rules: null, error: "Overseas limit must be between 0 and maximum squad size." };
  if (!isIntInRange(retentions, 0, Math.min(10, maxSquad))) return { rules: null, error: "Retentions must be between 0 and 10 (and not exceed max squad)." };
  if (!isIntInRange(minBase, 5, 500)) return { rules: null, error: "Minimum base reserve must be between ₹5L and ₹500L." };
  if (!isIntInRange(timerSec, 5, 60)) return { rules: null, error: "Lot timer must be between 5 and 60 seconds." };
  if (!isIntInRange(extendSec, 0, 15)) return { rules: null, error: "Bid extension must be between 0 and 15 seconds." };
  for (const [k, val] of Object.entries(inc)) {
    if (!isIntInRange(val, 1, 200)) {
      return { rules: null, error: `Bid increment (${k}) must be an integer between ₹1L and ₹200L.` };
    }
  }

  return {
    rules: {
      purse,
      minSquad,
      maxSquad,
      maxOverseas,
      retentions,
      minBase,
      timer: timerSec * 1000,
      extend: extendSec * 1000,
      increments: inc,
      isCustom: true,
      label: "Custom rules (not official IPL rules)",
    },
    error: null,
  };
}

// Fictional demo players for Mega Auction (kept completely separate from IPL 2027 data).
export const demoPool = (): Player[] => Array.from({ length: 60 }, (_, i) => ({
  id: i,
  name: `Demo Player ${i + 1}`,
  role: ROLES[i % 6],
  overseas: i % 4 === 0,
  nationality: i % 4 === 0 ? "Overseas (Demo)" : "India (Demo)",
  base: [200, 100, 50, 30][i % 4],
  rating: 50 + ((i * 37) % 46),
  confidence: 1,
}));

export const newRoom = (code: string, host: string, opts: NewRoomOptions = {}): Room => {
  const now = opts.now ?? Date.now();
  const mode = normalizeMode(opts.mode);

  if (mode === "ipl2027" && opts.ipl2027Data) {
    const d = opts.ipl2027Data;
    const iplRules: AuctionRules = {
      purse: d.rules.totalPurseL,
      minSquad: d.rules.minSquad,
      maxSquad: d.rules.maxSquad,
      maxOverseas: d.rules.maxOverseas,
      retentions: 0,
      minBase: d.rules.minBase,
      timer: 15000,
      extend: 5000,
      increments: { ...DEFAULT_INCREMENTS },
      isCustom: false,
      label: `IPL 2027 pre-auction state (${d.partial ? "partial data" : "verified"})`,
    };

    const teams: Team[] = d.teams.map(t => ({
      id: t.id,
      purse: t.startingPurseL,
      squad: t.retainedPlayers.map((rp, idx) => ({
        id: rp.id ?? -(idx + 1),
        name: rp.name,
        role: rp.role,
        overseas: rp.overseas,
        nationality: rp.nationality,
        capped: rp.capped ?? null,
        base: rp.retentionPriceL,
        rating: rp.rating ?? null,
        confidence: typeof rp.confidence === "number" ? rp.confidence : (rp.rating != null ? 1 : 0),
        stats: rp.stats,
        price: rp.retentionPriceL,
        retained: true,
      })),
    }));

    return {
      code,
      host,
      hostName: sanitizeDisplayName(opts.hostName, "Host"),
      mode,
      isPublic: Boolean(opts.isPublic),
      rules: iplRules,
      dataMeta: {
        sourceUrls: [...d.sourceUrls],
        fetchedAt: d.fetchedAt,
        partial: d.partial,
        missingSections: [...d.missingSections],
      },
      status: "waiting",
      teams,
      pool: d.pool.map(p => ({ ...p })),
      lot: 0,
      bid: 0,
      endsAt: 0,
      createdAt: now,
      lastActivityAt: now,
    };
  }

  const validated = validateMegaRules(opts.megaRules);
  const rules = validated.rules ?? { ...DEFAULT_MEGA_RULES, increments: { ...DEFAULT_INCREMENTS } };

  return {
    code,
    host,
    hostName: sanitizeDisplayName(opts.hostName, "Host"),
    mode,
    isPublic: Boolean(opts.isPublic),
    rules,
    status: "waiting",
    teams: IDS.map(id => ({ id, purse: rules.purse, squad: [] })),
    pool: demoPool(),
    lot: 0,
    bid: 0,
    endsAt: 0,
    createdAt: now,
    lastActivityAt: now,
  };
};

// ============================================================================
// PHASE 1: LOBBIES, QUICK PLAY, HOST TRANSFER & CLEANUP
// ============================================================================
export const takenFranchises = (r: Room): number => r.teams.filter(t => !!t.owner).length;
export const freeFranchises = (r: Room): number => r.teams.length - takenFranchises(r);

export function validateJoin(r: Room | undefined, token: string): string | null {
  if (!r) return "No room found with that code. Check the 6-digit code and try again.";
  const isMember = r.host === token || r.teams.some(t => t.owner === token);
  if (isMember) return null;
  if (r.status === "live") return "This auction has already started. Only existing franchises can rejoin.";
  if (r.status === "done") return "This auction has already ended.";
  if (freeFranchises(r) <= 0) return "This room is full (all 10 franchises are taken).";
  return null;
}

export function listPublicRooms(rooms: Iterable<Room>): PublicRoomSummary[] {
  const out: PublicRoomSummary[] = [];
  for (const r of rooms) {
    if (!r.isPublic || r.status !== "waiting") continue;
    const taken = takenFranchises(r);
    const free = r.teams.length - taken;
    if (free <= 0) continue;
    out.push({
      code: r.code,
      mode: r.mode,
      hostName: r.hostName,
      free,
      taken,
      total: r.teams.length,
      isCustom: r.rules.isCustom,
      createdAt: r.createdAt,
    });
  }
  return out.sort((a, b) => b.taken - a.taken || a.createdAt - b.createdAt || a.code.localeCompare(b.code));
}

export function findQuickPlayRoom(rooms: Iterable<Room>, mode?: Mode): Room | null {
  const candidates: Room[] = [];
  for (const r of rooms) {
    if (!r.isPublic || r.status !== "waiting") continue;
    if (mode && r.mode !== mode) continue;
    if (freeFranchises(r) <= 0) continue;
    candidates.push(r);
  }
  if (candidates.length === 0) return null;
  candidates.sort((a, b) =>
    takenFranchises(b) - takenFranchises(a) ||
    a.createdAt - b.createdAt ||
    a.code.localeCompare(b.code)
  );
  return candidates[0];
}

export function reconcileHost(
  r: Room,
  onlineTokens: Set<string>,
  now: number,
  transferAfterMs = LOBBY_TIMINGS.hostTransferMs
): { changed: boolean; transferredTo?: string } {
  if (onlineTokens.has(r.host)) {
    if (r.hostDisconnectedAt !== undefined) {
      r.hostDisconnectedAt = undefined;
      return { changed: true };
    }
    return { changed: false };
  }

  let changed = false;
  if (r.hostDisconnectedAt === undefined) {
    r.hostDisconnectedAt = now;
    changed = true;
  }

  if (now - r.hostDisconnectedAt < transferAfterMs) {
    return { changed };
  }

  const ownerCandidate = r.teams.find(t => t.owner && onlineTokens.has(t.owner))?.owner;
  const fallbackCandidate = Array.from(onlineTokens).sort()[0];
  const nextHost = ownerCandidate || fallbackCandidate;
  if (!nextHost) return { changed };

  r.host = nextHost;
  r.hostDisconnectedAt = undefined;
  r.lastActivityAt = now;
  const nextTeam = r.teams.find(t => t.owner === nextHost);
  r.hostName = nextTeam ? `${nextTeam.id} (Host)` : "Host";
  return { changed: true, transferredTo: nextHost };
}

export function shouldRemoveRoom(
  r: Room,
  onlineCount: number,
  now: number,
  timings = LOBBY_TIMINGS
): boolean {
  if (onlineCount > 0) return false;
  const idleMs = now - r.lastActivityAt;
  if (r.status === "waiting") return idleMs >= timings.emptyWaitingRemoveMs;
  if (r.status === "done") return idleMs >= timings.doneRemoveMs;
  return idleMs >= timings.abandonedRemoveMs;
}

// ============================================================================
// AUCTION BIDDING & LOT CLOSURE (SERVER-AUTHORITATIVE)
// ============================================================================
export const nextBid = (r: Room): number => {
  if (!r.leader) return r.pool[r.lot].base;
  const inc = r.rules.increments;
  if (r.bid < 100) return r.bid + inc.under100;
  if (r.bid < 200) return r.bid + inc.under200;
  if (r.bid < 500) return r.bid + inc.under500;
  return r.bid + inc.over500;
};

export function placeBid(r: Room, teamId: string, amount: number, now: number): string | null {
  const t = r.teams.find(x => x.id === teamId);
  if (r.status !== "live" || now >= r.endsAt) return "Bidding is closed";
  if (!t) return "Pick a franchise first";
  if (r.leader === teamId) return "You already hold the highest bid";
  if (amount !== nextBid(r)) return "The price moved. Bid again";
  const p = r.pool[r.lot];
  if (t.squad.length >= r.rules.maxSquad) return "Squad is full";
  if (p.overseas && t.squad.filter(x => x.overseas).length >= r.rules.maxOverseas) return "Overseas limit reached";
  const reserve = Math.max(0, r.rules.minSquad - t.squad.length - 1) * r.rules.minBase;
  if (t.purse - amount < reserve) return "Keep enough purse to fill your minimum squad";
  r.bid = amount;
  r.leader = teamId;
  r.lastActivityAt = now;
  if (r.endsAt - now < r.rules.extend) r.endsAt = now + r.rules.extend;
  return null;
}

export function closeLot(r: Room, now: number): string {
  const p = r.pool[r.lot], t = r.teams.find(x => x.id === r.leader);
  if (t) {
    t.purse -= r.bid;
    t.squad.push({ ...p, price: r.bid });
  }
  const msg = t ? `SOLD: ${p.name} to ${t.id} for ₹${r.bid}L` : `UNSOLD: ${p.name}`;
  r.lot++;
  r.bid = 0;
  r.leader = undefined;
  r.endsAt = now + r.rules.timer;
  r.lastActivityAt = now;
  if (r.lot >= r.pool.length) r.status = "done";
  return msg;
}

// ============================================================================
// PHASE 4: ROLE-RELATIVE RATINGS, CONFIDENCE, RANKING & AWARDS
// ============================================================================
const NEUTRAL_RATING = 50;
const SMALL_SAMPLE_K = 8;

/**
 * Rates players relative to others in the same role, giving extra weight to
 * recent matches and shrinking small samples toward the role mean.
 * Missing data lowers confidence; it never sets ability to zero.
 */
export function ratePlayersByRole(players: Player[]): Player[] {
  const byRole = new Map<Role, Player[]>();
  for (const p of players) {
    const arr = byRole.get(p.role) ?? [];
    arr.push(p);
    byRole.set(p.role, arr);
  }

  const rawById = new Map<number, { raw: number; confidence: number }>();

  for (const [, group] of byRole.entries()) {
    const vals: number[] = [];
    for (const p of group) {
      const s = p.stats;
      if (!s) continue;
      const careerParts: number[] = [];
      if (typeof s.battingIndex === "number" && (p.role === "BAT" || p.role === "WK" || p.role === "AR")) {
        careerParts.push(s.battingIndex);
      }
      if (typeof s.bowlingIndex === "number" && (p.role === "BOWL" || p.role === "AR")) {
        careerParts.push(s.bowlingIndex);
      }
      const career = careerParts.length > 0 ? careerParts.reduce((a, b) => a + b, 0) / careerParts.length : null;
      const recent = typeof s.recentFormIndex === "number" ? s.recentFormIndex : null;
      if (career === null && recent === null) continue;
      // Weight recent matches higher (65% recent, 35% career when both present)
      const combined = recent !== null && career !== null ? 0.65 * recent + 0.35 * career : (recent ?? career)!;
      vals.push(combined);
    }

    const mean = vals.length > 0 ? vals.reduce((a, b) => a + b, 0) / vals.length : NEUTRAL_RATING;
    const variance = vals.length > 0 ? vals.reduce((a, b) => a + (b - mean) ** 2, 0) / vals.length : 0;
    const sd = Math.sqrt(variance) || 1;

    for (const p of group) {
      const s = p.stats;
      if (!s) {
        rawById.set(p.id, { raw: p.rating ?? NEUTRAL_RATING, confidence: p.rating !== null ? 1 : 0 });
        continue;
      }
      const careerParts: number[] = [];
      if (typeof s.battingIndex === "number" && (p.role === "BAT" || p.role === "WK" || p.role === "AR")) {
        careerParts.push(s.battingIndex);
      }
      if (typeof s.bowlingIndex === "number" && (p.role === "BOWL" || p.role === "AR")) {
        careerParts.push(s.bowlingIndex);
      }
      const career = careerParts.length > 0 ? careerParts.reduce((a, b) => a + b, 0) / careerParts.length : null;
      const recent = typeof s.recentFormIndex === "number" ? s.recentFormIndex : null;
      const n = (s.matches ?? 0) + (s.recentMatches ?? 0) * 1.5;

      if ((career === null && recent === null) || n <= 0) {
        rawById.set(p.id, { raw: NEUTRAL_RATING, confidence: 0 });
        continue;
      }

      const combined = recent !== null && career !== null ? 0.65 * recent + 0.35 * career : (recent ?? career)!;
      const z = Math.max(-2.5, Math.min(2.5, (combined - mean) / sd));
      const roleRelative = Math.max(0, Math.min(100, 50 + z * 18));
      const confidence = Math.max(0, Math.min(1, n / (n + SMALL_SAMPLE_K)));
      // Shrink small samples smoothly toward neutral role average (50), never zero
      const shrunk = confidence * roleRelative + (1 - confidence) * NEUTRAL_RATING;
      rawById.set(p.id, { raw: Math.round(shrunk), confidence: +confidence.toFixed(2) });
    }
  }

  return players.map(p => {
    const r = rawById.get(p.id);
    if (!r) return p;
    return { ...p, rating: r.raw, confidence: r.confidence };
  });
}

function playerAbility(p: Player): number {
  return p.rating === null ? NEUTRAL_RATING : p.rating;
}

function playerConfidence(p: Player): number {
  if (typeof p.confidence === "number") return Math.max(0, Math.min(1, p.confidence));
  return p.rating === null ? 0 : 1;
}

export function rankTeams(
  teams: Team[],
  weights: ScoreWeights = DEFAULT_SCORE_WEIGHTS
): RankedTeam[] {
  const totalWeight =
    weights.batting + weights.bowling + weights.recentForm + weights.balance + weights.depth + weights.value;
  const norm = totalWeight > 0 ? totalWeight : 100;

  return teams.map(t => {
    const topAvg = (roles: Role[], n: number) => {
      const vals = t.squad
        .filter(p => roles.includes(p.role))
        .map(p => playerAbility(p))
        .sort((a, b) => b - a)
        .slice(0, n);
      return vals.length > 0 ? vals.reduce((a, b) => a + b, 0) / n : 0;
    };

    const batting = topAvg(["BAT", "WK", "AR"], 5);
    const bowling = topAvg(["BOWL", "AR"], 5);

    // Recent form uses verified recentFormIndex ONLY (never copies overall rating);
    // missing recent form uses neutral prior 50 and lowers reported confidence.
    const recentVals = t.squad
      .map(p => typeof p.stats?.recentFormIndex === "number" ? p.stats.recentFormIndex : null)
      .filter((v): v is number => v !== null)
      .sort((a, b) => b - a)
      .slice(0, 11);
    const hasRecentData = recentVals.length > 0;
    const recentForm = t.squad.length === 0
      ? 0
      : hasRecentData
        ? (recentVals.reduce((a, b) => a + b, 0) + Math.max(0, Math.min(11, t.squad.length) - recentVals.length) * NEUTRAL_RATING) / Math.min(11, Math.max(11, t.squad.length))
        : NEUTRAL_RATING;

    const need: [Role, number][] = [["WK", 2], ["BAT", 5], ["AR", 3], ["BOWL", 6]];
    const balance = need.reduce(
      (s, [role, n]) => s + Math.min(t.squad.filter(p => p.role === role).length, n),
      0
    ) / 16 * 100;

    const depthVals = t.squad.slice().sort((a, b) => playerAbility(b) - playerAbility(a)).slice(11, 18);
    const depth = depthVals.length > 0
      ? depthVals.reduce((a, b) => a + playerAbility(b), 0) / 7
      : 0;

    // Value for money: average rating points per ₹100L spent (capped 0..100)
    const totalSpent = t.squad.reduce((s, p) => s + p.price, 0);
    const avgAbility = t.squad.length > 0
      ? t.squad.reduce((s, p) => s + playerAbility(p), 0) / t.squad.length
      : 0;
    const expectedPricePerPlayer = Math.max(30, avgAbility * 5);
    const actualAvgPrice = t.squad.length > 0 ? totalSpent / t.squad.length : 0;
    const value = t.squad.length === 0
      ? 0
      : Math.max(0, Math.min(100, 50 + ((expectedPricePerPlayer - actualAvgPrice) / expectedPricePerPlayer) * 50));

    const confidence = t.squad.length > 0
      ? Math.round((t.squad.reduce((s, p) => s + playerConfidence(p), 0) / t.squad.length) * 100)
      : 0;

    const score = +(
      (
        batting * weights.batting +
        bowling * weights.bowling +
        recentForm * weights.recentForm +
        balance * weights.balance +
        depth * weights.depth +
        value * weights.value
      ) / norm
    ).toFixed(1);

    const bR = Math.round(batting);
    const bwR = Math.round(bowling);
    const rfR = Math.round(recentForm);
    const balR = Math.round(balance);
    const dR = Math.round(depth);
    const vR = Math.round(value);

    const explanation = [
      `Batting ${bR} (${weights.batting}% weight)`,
      `Bowling ${bwR} (${weights.bowling}% weight)`,
      `Recent form ${rfR} (${weights.recentForm}% weight)`,
      `Balance ${balR} (${weights.balance}% weight)`,
      `Depth ${dR} (${weights.depth}% weight)`,
      `Value ${vR} (${weights.value}% weight)`,
      confidence < 100
        ? `Data confidence ${confidence}% (missing stats use neutral prior ${NEUTRAL_RATING}, not 0)`
        : `Data confidence 100%`,
    ];

    return {
      id: t.id,
      score,
      batting: bR,
      bowling: bwR,
      recentForm: rfR,
      balance: balR,
      depth: dR,
      value: vR,
      confidence,
      purse: t.purse,
      squadCount: t.squad.length,
      explanation,
    };
  }).sort((a, b) =>
    // Deterministic tie-breakers
    b.score - a.score ||
    b.confidence - a.confidence ||
    b.balance - a.balance ||
    b.purse - a.purse ||
    a.id.localeCompare(b.id)
  );
}

// Backwards-compatible wrapper
export const rank = (teams: Team[]) => rankTeams(teams);

export function computeAwards(teams: Team[], ranked: RankedTeam[]): AwardEntry[] {
  const pickTop = (fn: (r: RankedTeam) => number, tie?: (a: RankedTeam, b: RankedTeam) => number): RankedTeam | null => {
    if (ranked.length === 0) return null;
    const sorted = [...ranked].sort((a, b) =>
      fn(b) - fn(a) || (tie ? tie(a, b) : 0) || b.score - a.score || a.id.localeCompare(b.id)
    );
    return sorted[0];
  };

  const bestSquad = ranked[0] ?? null;
  const bestBatting = pickTop(r => r.batting);
  const bestBowling = pickTop(r => r.bowling);
  const bestBalance = pickTop(r => r.balance);

  let costliest: { teamId: string; player: SignedPlayer } | null = null;
  let bargain: { teamId: string; player: SignedPlayer; surplus: number } | null = null;

  for (const t of teams) {
    for (const p of t.squad) {
      if (p.retained) continue;
      if (
        !costliest ||
        p.price > costliest.player.price ||
        (p.price === costliest.player.price && p.name.localeCompare(costliest.player.name) < 0)
      ) {
        costliest = { teamId: t.id, player: p };
      }
      if (p.rating !== null) {
        const expected = Math.max(p.base, p.rating * 6);
        const surplus = expected - p.price;
        if (
          !bargain ||
          surplus > bargain.surplus ||
          (surplus === bargain.surplus && p.price < bargain.player.price) ||
          (surplus === bargain.surplus && p.price === bargain.player.price && p.name.localeCompare(bargain.player.name) < 0)
        ) {
          bargain = { teamId: t.id, player: p, surplus };
        }
      }
    }
  }

  return [
    {
      key: "bestSquad",
      title: "Best Squad",
      teamId: bestSquad?.id ?? null,
      detail: bestSquad ? `Score ${bestSquad.score} pts` : "No teams",
    },
    {
      key: "bestBatting",
      title: "Best Batting",
      teamId: bestBatting?.id ?? null,
      detail: bestBatting ? `Batting ${bestBatting.batting}` : "No teams",
    },
    {
      key: "bestBowling",
      title: "Best Bowling",
      teamId: bestBowling?.id ?? null,
      detail: bestBowling ? `Bowling ${bestBowling.bowling}` : "No teams",
    },
    {
      key: "bestBalance",
      title: "Best Balance",
      teamId: bestBalance?.id ?? null,
      detail: bestBalance ? `Balance ${bestBalance.balance}` : "No teams",
    },
    {
      key: "biggestBargain",
      title: "Biggest Bargain",
      teamId: bargain?.teamId ?? null,
      playerName: bargain?.player.name,
      detail: bargain
        ? `${bargain.player.name} at ₹${bargain.player.price}L (rating ${bargain.player.rating})`
        : "Requires rated auction buys",
    },
    {
      key: "costliestSigning",
      title: "Costliest Signing",
      teamId: costliest?.teamId ?? null,
      playerName: costliest?.player.name,
      detail: costliest
        ? `${costliest.player.name} for ₹${costliest.player.price}L`
        : "No auction buys yet",
    },
  ];
}
