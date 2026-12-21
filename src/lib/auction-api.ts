"use client";

import { getSupabaseBrowserClient } from "./supabase";
import type {
  AuctionMode,
  MegaRulesInput,
  PlayerView,
  PublicRoomSummary,
  RoomState,
  RpcResult,
} from "./types";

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

export async function createRoom(options: {
  mode?: AuctionMode;
  isPrivate?: boolean;
  hostName?: string;
  rules?: MegaRulesInput | null;
}): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("create_room", {
    p_mode: options.mode ?? "mega",
    p_is_private: options.isPrivate ?? true,
    p_host_name: options.hostName?.trim() || "Host",
    p_rules: options.mode === "mega" ? options.rules ?? null : null,
  });
  if (error) return { error: error.message };
  return data as RpcResult;
}

export async function quickPlay(
  mode: AuctionMode = "mega",
  hostName = "Host"
): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("quick_play", {
    p_mode: mode,
    p_host_name: hostName.trim() || "Host",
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

export async function joinRoom(code: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("join_room", { p_code: code.trim() });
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

export async function startAuction(code: string): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("start_auction", { p_code: code });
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

export async function getRoomState(code: string): Promise<RoomState> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("get_room_state", { p_code: code.trim() });
  if (error) throw new Error(error.message);
  const state = data as RoomState;
  if (state.error) throw new Error(state.error);
  return state;
}

export async function searchPlayers(options: {
  query?: string;
  role?: string;
  poolType?: AuctionMode;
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
    .select("id,name,role,overseas,nationality,capped,base_price,rating,verified,photo_url", {
      count: "exact",
    })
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
    base: p.base_price,
    rating: p.rating,
    verified: p.verified,
    photoUrl: p.photo_url,
  }));

  return { players, total: count ?? 0 };
}
