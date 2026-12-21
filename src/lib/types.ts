export type Role = "BAT" | "BOWL" | "AR" | "WK";
export type AuctionMode = "replay_2027" | "mega";
export type RoomStatus = "waiting" | "live" | "done";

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
  recentFormIndex?: number;
  battingIndex?: number;
  bowlingIndex?: number;
  runs?: number;
  strikeRate?: number;
  wickets?: number;
  economy?: number;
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
  base: number;
  rating: number | null;
  confidence?: number | null;
  stats?: PlayerStatsView | null;
  verified?: boolean;
  photoUrl?: string | null;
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
  squad: SquadPlayerView[];
}

export interface ResultRow {
  id: string;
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
  mode: AuctionMode;
  hostName: string;
  free: number;
  taken: number;
  total: number;
  isCustom?: boolean;
  createdAt: string;
}

export interface RoomState {
  error?: string | null;
  code: string;
  mode: AuctionMode;
  isPrivate?: boolean;
  hostName?: string;
  status: RoomStatus;
  isHost: boolean;
  mine: string | null;
  rules?: RoomRulesView;
  lot: number;
  total: number;
  player: PlayerView | null;
  bid: number;
  leader: string | null;
  next: number;
  lotEndsAt: string | null;
  serverNow: string;
  last: string | null;
  teams: TeamView[];
  results: ResultRow[] | null;
  awards?: AwardEntry[] | null;
}

export interface RpcResult {
  error: string | null;
  code?: string;
  mine?: string;
  expected?: number;
  message?: string;
  status?: string;
  isPrivate?: boolean;
  joinedExisting?: boolean;
}
