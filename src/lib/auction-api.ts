"use client";

import { getSupabaseBrowserClient } from "./supabase";
import type {
  AuctionMode,
  ChatMessage,
  LotBidEntry,
  MegaRulesInput,
  PlayerView,
  PublicResultsPayload,
  PublicRoomSummary,
  RoomState,
  RpcResult,
  SaleLogEntry,
} from "./types";
import type { RulePresetKey } from "./format";

export async function ensureSignedIn() {
  const supabase = getSupabaseBrowserClient();
  const { data: sessionData } = await supabase.auth.getSession();
  if (sessionData.session?.user) {
    return sessionData.session.user;
  }

  const { data, error } = await supabase.auth.signInAnonymously();
  if (error) throw new Error(error.message);
  if (!data.user) throw new Error("Unable to sign in.");
  return data.user;
}

export async function getProfile(): Promise<{ userId: string; displayName: string | null }> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("get_profile");
  if (error) throw new Error(error.message);
  const res = data as { error: string | null; userId?: string; displayName?: string | null };
  if (res.error) throw new Error(res.error);
  return { userId: res.userId ?? "", displayName: res.displayName ?? null };
}

export async function setProfileName(name: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("set_profile_name", { p_name: name });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function createRoom(options: {
  mode?: AuctionMode;
  isPrivate?: boolean;
  hostName?: string;
  roomName?: string;
  preset?: RulePresetKey | "custom";
  rules?: MegaRulesInput | null;
}): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("create_room", {
    p_mode: options.mode ?? "replay_2027",
    p_is_private: options.isPrivate ?? true,
    p_host_name: options.hostName?.trim() || null,
    p_rules: options.rules ?? null,
    p_room_name: options.roomName?.trim() || "Auction Room",
    p_preset: options.preset ?? "custom",
  });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function quickPlay(
  mode: AuctionMode = "replay_2027",
  hostName?: string
): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("quick_play", {
    p_mode: mode,
    p_host_name: hostName?.trim() || null,
  });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function listPublicRooms(): Promise<PublicRoomSummary[]> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("list_public_rooms");
  if (error) throw new Error(error.message);
  return Array.isArray(data) ? (data as PublicRoomSummary[]) : [];
}

export async function setRoomVisibility(code: string, isPrivate: boolean): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("set_room_visibility", {
    p_code: code.trim(),
    p_is_private: isPrivate,
  });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function joinRoom(code: string, asSpectator = false): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("join_room", {
    p_code: code.trim(),
    p_as_spectator: asSpectator,
  });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function leaveRoom(code: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("leave_room", { p_code: code.trim() });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function pickTeam(code: string, teamId: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("pick_team", {
    p_code: code,
    p_team_id: teamId,
  });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function setReady(code: string, ready: boolean): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("set_ready", {
    p_code: code,
    p_ready: ready,
  });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function kickMember(
  code: string,
  targetUserId: string,
  confirmLeader = false
): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("kick_member", {
    p_code: code,
    p_target_user_id: targetUserId,
    p_confirm_leader: confirmLeader,
  });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function transferHost(code: string, targetUserId: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("transfer_host", {
    p_code: code,
    p_target_user_id: targetUserId,
  });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function startAuction(code: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("start_auction", { p_code: code });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function pauseAuction(code: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("pause_auction", { p_code: code });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function resumeAuction(code: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("resume_auction", { p_code: code });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function skipLot(code: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("skip_lot", { p_code: code });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function markNotInterested(code: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("mark_not_interested", { p_code: code });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function placeBid(code: string, amount: number): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("place_bid", {
    p_code: code,
    p_amount: amount,
  });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function finalizeLot(code: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("finalize_lot", { p_code: code });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function endAuction(code: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("end_auction", { p_code: code });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function rematchRoom(code: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("rematch_room", { p_code: code });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function sendChatMessage(code: string, text: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("send_chat_message", {
    p_code: code,
    p_text: text,
  });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function getChatMessages(code: string, limit = 100): Promise<ChatMessage[]> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("get_chat_messages", {
    p_code: code,
    p_limit: limit,
  });
  if (error) throw new Error(error.message);
  const res = data as { error: string | null; messages?: ChatMessage[] };
  if (res.error) throw new Error(res.error);
  return res.messages ?? [];
}

export async function getLotBids(code: string): Promise<LotBidEntry[]> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("get_lot_bids", { p_code: code });
  if (error) return [];
  const res = data as { error: string | null; bids?: LotBidEntry[] };
  return res.bids ?? [];
}

export async function getSalesLog(code: string, teamId?: string): Promise<SaleLogEntry[]> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("get_sales_log", {
    p_code: code,
    p_team_id: teamId || null,
  });
  if (error) return [];
  const res = data as { error: string | null; sales?: SaleLogEntry[] };
  return res.sales ?? [];
}

export async function getRoomState(code: string): Promise<RoomState> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("get_room_state", { p_code: code.trim() });
  if (error) throw new Error(error.message);
  const state = data as RoomState;
  if (state.error) {
    const err = new Error(state.error) as Error & { kicked?: boolean };
    err.kicked = Boolean(state.kicked);
    throw err;
  }
  return state;
}

export async function getPublicResults(code: string): Promise<PublicResultsPayload> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("get_public_results", { p_code: code.trim() });
  if (error) return { error: error.message };
  return data as PublicResultsPayload;
}

export async function searchPlayers(options: {
  query?: string;
  role?: string;
  poolType?: "replay_2027" | "mega_real" | "mega";
  page?: number;
  pageSize?: number;
}): Promise<{ players: PlayerView[]; total: number }> {
  const supabase = getSupabaseBrowserClient();
  const page = Math.max(1, options.page ?? 1);
  const pageSize = Math.min(25, Math.max(1, options.pageSize ?? 12));
  const from = (page - 1) * pageSize;
  const to = from + pageSize - 1;

  let q = supabase
    .from("players")
    .select(
      "id,name,role,overseas,nationality,capped,age,batting_style,bowling_style,base_price,rating,confidence,stats,verified,photo_url,source_url,source_date",
      { count: "exact" }
    )
    .order("rating", { ascending: false, nullsFirst: false })
    .range(from, to);

  if (options.poolType) q = q.eq("pool_type", options.poolType);
  if (options.role && options.role !== "ALL") q = q.eq("role", options.role);
  if (options.query?.trim()) q = q.ilike("name", `%${options.query.trim()}%`);

  const { data, count, error } = await q;
  if (error) throw new Error(error.message);

  const players: PlayerView[] = (data ?? []).map((p) => ({
    id: p.id,
    name: p.name,
    role: p.role,
    overseas: p.overseas,
    nationality: p.nationality,
    capped: p.capped,
    age: p.age,
    battingStyle: p.batting_style,
    bowlingStyle: p.bowling_style,
    base: p.base_price,
    rating: p.rating,
    confidence: p.confidence,
    stats: p.stats,
    verified: p.verified,
    photoUrl: p.photo_url,
    sourceUrl: p.source_url,
    sourceDate: p.source_date,
  }));

  return { players, total: count ?? 0 };
}
