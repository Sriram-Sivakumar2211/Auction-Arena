"use client";

import { getSupabaseBrowserClient } from "./supabase";
import type { AuctionMode, PlayerView, RoomState, RpcResult } from "./types";

export async function ensureSignedIn() {
  const supabase = getSupabaseBrowserClient();
  const { data: sessionData } = await supabase.auth.getSession();
  if (sessionData.session?.user) {
    return sessionData.session.user;
  }

  // Anonymous sign-in for frictionless $0 multiplayer (enable in Supabase Auth settings)
  const { data, error } = await supabase.auth.signInAnonymously();
  if (error) throw new Error(error.message);
  if (!data.user) throw new Error("Unable to sign in.");
  return data.user;
}

export async function createRoom(mode: AuctionMode = "mega", isPrivate = true): Promise<RpcResult> {
  const supabase = getSupabaseBrowserClient();
  const { data, error } = await supabase.rpc("create_room", {
    p_mode: mode,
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

/**
 * Paginated player search to avoid fetching the complete player database.
 */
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
    .select("id,name,role,overseas,base_price,rating,verified,photo_url", { count: "exact" })
    .order("rating", { ascending: false })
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
    base: p.base_price,
    rating: p.rating,
    verified: p.verified,
    photoUrl: p.photo_url,
  }));

  return { players, total: count ?? 0 };
}
