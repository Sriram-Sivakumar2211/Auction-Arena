export type Role = "BAT" | "BOWL" | "AR" | "WK";
export type AuctionMode = "replay_2027" | "mega";
export type RoomStatus = "waiting" | "live" | "done";

export interface PlayerView {
  id: number;
  name: string;
  role: Role;
  overseas: boolean;
  base: number;
  rating: number;
  verified?: boolean;
  photoUrl?: string | null;
}

export interface SquadPlayerView extends PlayerView {
  price: number;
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
  balance: number;
  depth: number;
  purse: number;
}

export interface RoomState {
  error?: string | null;
  code: string;
  mode: AuctionMode;
  status: RoomStatus;
  isHost: boolean;
  mine: string | null;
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
}

export interface RpcResult {
  error: string | null;
  code?: string;
  mine?: string;
  expected?: number;
  message?: string;
  status?: string;
}
