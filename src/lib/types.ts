export type Role = "BAT" | "BOWL" | "AR" | "WK";
export type AuctionMode = "replay_2027" | "mega";
export type RoomStatus = "waiting" | "live" | "done";
export type MemberRole = "player" | "spectator";

export interface BidIncrements {
  under100: number;
  under200: number;
  under500: number;
  over500: number;
}

export interface MegaRulesInput {
  purse?: number;
  minSquad?: number;
  maxSquad?: number;
  maxOverseas?: number;
  retentions?: number;
  minBase?: number;
  timerSec?: number;
  extendSec?: number;
  increments?: Partial<BidIncrements>;
}

export interface RoomRulesView {
  purse: number;
  minSquad: number;
  maxSquad: number;
  maxOverseas: number;
  retentions: number;
  minBase: number;
  timer: number;
  extend: number;
  increments: BidIncrements;
  isCustom: boolean;
  label: string;
}

export interface PlayerStatsView {
  matches?: number;
  recentMatches?: number;
  lastSeason?: string;
  recentFormIndex?: number;
  battingIndex?: number;
  bowlingIndex?: number;
  runs?: number;
  strikeRate?: number;
  wickets?: number;
  economy?: number;
  recentRuns?: number;
  recentWickets?: number;
  source?: string;
  updatedAt?: string;
}

export interface PlayerView {
  id: number;
  name: string;
  role: Role;
  overseas: boolean;
  nationality?: string | null;
  capped?: boolean | null;
  age?: number | null;
  battingStyle?: string | null;
  bowlingStyle?: string | null;
  base: number;
  rating: number | null;
  confidence?: number | null;
  stats?: PlayerStatsView | null;
  verified?: boolean;
  era?: "active" | "classic";
  photoUrl?: string | null;
  sourceUrl?: string | null;
  sourceDate?: string | null;
}

export interface SquadPlayerView extends PlayerView {
  price: number;
  isRetained?: boolean;
}

export interface TeamView {
  id: string;
  purse: number;
  taken: boolean;
  isMine: boolean;
  ownerId?: string | null;
  ownerName?: string | null;
  isReady?: boolean;
  optedOut?: boolean;
  ineligible?: boolean;
  ineligibleReason?: string | null;
  squadCount?: number;
  overseasCount?: number;
  squad?: SquadPlayerView[];
}

export interface RoomStaticState {
  error?: string | null;
  kicked?: boolean;
  code: string;
  roomName: string;
  mode: AuctionMode;
  total: number;
  includeClassic?: boolean;
  rules: RoomRulesView;
  playerSets: PlayerSetView[];
}

export interface RoomDynamicState {
  error?: string | null;
  kicked?: boolean;
  code: string;
  roomName?: string;
  mode: AuctionMode;
  isPrivate?: boolean;
  hostId?: string;
  hostName?: string;
  status: RoomStatus;
  isPaused?: boolean;
  pausedRemainingMs?: number | null;
  isHost: boolean;
  myRole?: MemberRole;
  myReady?: boolean;
  mine: string | null;
  lot: number;
  total: number;
  roundNumber?: number;
  unsoldCount?: number;
  currentSet?: PlayerSetView | null;
  upcomingPlayers?: Array<{
    id: number;
    name: string;
    role: Role;
    overseas: boolean;
    base: number;
    rating: number | null;
  }>;
  player: PlayerView | null;
  bid: number;
  bidSeq?: number;
  leader: string | null;
  leaderName?: string | null;
  next: number;
  lotEndsAt: string | null;
  serverNow: string;
  last: string | null;
  optedOutTeams?: string[];
  rematchCode?: string | null;
  teams: TeamView[];
  mySquad?: SquadPlayerView[];
  members?: MemberView[];
  spectators?: MemberView[];
  lotBids?: LotBidEntry[];
  salesLog?: SaleLogEntry[];
  results?: ResultRow[] | null;
  unclaimedResults?: ResultRow[] | null;
  awards?: AwardEntry[] | null;
}

export interface LotPatchEvent {
  lot: number;
  bid: number;
  leader: string;
  leaderName?: string | null;
  next: number;
  bidSeq: number;
  lotEndsAt: string;
  serverNow: string;
  bidEntry?: LotBidEntry;
  chatPatch?: { replaced: boolean; message: ChatMessage };
}

export interface LotClosedEvent {
  status: RoomStatus;
  lot: number;
  last: string;
  bid?: number;
  leader?: string | null;
  next?: number;
  bidSeq: number;
  lotEndsAt?: string | null;
  serverNow: string;
  unsoldCount?: number;
  roundNumber?: number;
  player?: PlayerView | null;
  currentSet?: PlayerSetView | null;
  soldTeam?: {
    id: string;
    purse: number;
    squadCount: number;
    overseasCount: number;
  } | null;
  saleEntry?: (SaleLogEntry & {
    base?: number;
    rating?: number | null;
    nationality?: string | null;
    isRetained?: boolean;
  }) | null;
  chatMessages?: ChatMessage[];
}

export interface MemberView {
  userId: string;
  displayName: string;
  role: MemberRole;
  teamId: string | null;
  isReady: boolean;
  isHost: boolean;
  kicked?: boolean;
}

export interface PlayerSetView {
  name: string;
  role: Role;
  era?: "active" | "classic";
  startIndex: number;
  count: number;
  playerIds: number[];
}

export interface LotBidEntry {
  id: number;
  teamId: string;
  userId: string;
  senderName: string;
  amount: number;
  createdAt: string;
}

export interface SaleLogEntry {
  lotIndex: number;
  playerId: number;
  playerName: string;
  role: Role;
  overseas: boolean;
  teamId: string;
  price: number;
  soldAt: string;
}

export interface ChatMessage {
  id: number;
  kind: "user" | "system";
  userId?: string | null;
  senderName: string;
  messageType: string;
  text: string;
  meta?: Record<string, unknown> | null;
  createdAt: string;
}

export interface ResultRow {
  id: string;
  ownerName?: string | null;
  isClaimed?: boolean;
  underMinSquad?: boolean;
  minSquadWarning?: string | null;
  score: number;
  batting: number;
  bowling: number;
  recentForm?: number;
  balance: number;
  depth: number;
  value?: number;
  confidence?: number;
  squadCount?: number;
  purse: number;
  explanation?: string[];
}

export interface AwardEntry {
  key: string;
  title: string;
  teamId: string | null;
  playerName?: string;
  detail: string;
}

export interface PublicRoomSummary {
  code: string;
  roomName?: string;
  mode: AuctionMode;
  hostName: string;
  free: number;
  taken: number;
  total: number;
  timerSec?: number;
  isCustom?: boolean;
  createdAt: string;
}

export interface RoomState {
  error?: string | null;
  kicked?: boolean;
  kickedReason?: string | null;
  code: string;
  roomName?: string;
  mode: AuctionMode;
  isPrivate?: boolean;
  hostId?: string;
  hostName?: string;
  status: RoomStatus;
  isPaused?: boolean;
  pausedRemainingMs?: number | null;
  isHost: boolean;
  myRole?: MemberRole;
  myReady?: boolean;
  mine: string | null;
  rules?: RoomRulesView;
  lot: number;
  total: number;
  currentSet?: PlayerSetView | null;
  playerSets?: PlayerSetView[];
  player: PlayerView | null;
  bid: number;
  bidSeq?: number;
  leader: string | null;
  next: number;
  lotEndsAt: string | null;
  serverNow: string;
  last: string | null;
  optedOutTeams?: string[];
  rematchCode?: string | null;
  teams: TeamView[];
  members?: MemberView[];
  spectators?: MemberView[];
  lotBids?: LotBidEntry[];
  salesLog?: SaleLogEntry[];
  results: ResultRow[] | null;
  unclaimedResults?: ResultRow[] | null;
  awards?: AwardEntry[] | null;
}

export interface PublicResultsPayload {
  error: string | null;
  code?: string;
  roomName?: string;
  mode?: AuctionMode;
  rules?: RoomRulesView;
  status?: RoomStatus;
  teams?: TeamView[];
  results?: ResultRow[];
  unclaimedResults?: ResultRow[];
  awards?: AwardEntry[];
  salesLog?: SaleLogEntry[];
}

export interface RpcResult {
  error: string | null;
  code?: string;
  mine?: string;
  expected?: number;
  outbid?: boolean;
  closed?: boolean;
  deduplicated?: boolean;
  lot?: number;
  bid?: number;
  leader?: string | null;
  leaderName?: string | null;
  next?: number;
  bidSeq?: number;
  lotEndsAt?: string | null;
  purse?: number;
  serverNow?: string;
  bidEntry?: LotBidEntry;
  chatPatch?: { replaced: boolean; message: ChatMessage };
  message?: string;
  status?: string;
  isPrivate?: boolean;
  joinedExisting?: boolean;
  kicked?: boolean;
  requiresConfirm?: boolean;
  displayName?: string;
  rematchCode?: string;
  outcome?: string;
  nextLot?: number;
  roundNumber?: number;
  unsoldCount?: number;
  startLot?: number;
  firstPlayer?: string;
}
