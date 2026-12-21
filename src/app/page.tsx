"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import type { RealtimeChannel } from "@supabase/supabase-js";
import { getSupabaseBrowserClient } from "@/lib/supabase";
import {
  createRoom,
  endAuction,
  ensureSignedIn,
  finalizeLot,
  getRoomState,
  joinRoom,
  pickTeam,
  placeBid,
  startAuction,
} from "@/lib/auction-api";
import type { AuctionMode, RoomState } from "@/lib/types";

export default function AuctionArenaPage() {
  const [ready, setReady] = useState(false);
  const [userId, setUserId] = useState<string | null>(null);
  const [mode, setMode] = useState<AuctionMode>("mega");
  const [codeInput, setCodeInput] = useState("");
  const [activeCode, setActiveCode] = useState<string | null>(null);
  const [state, setState] = useState<RoomState | null>(null);
  const [msg, setMsg] = useState<string>("");
  const [isError, setIsError] = useState(false);
  const [busy, setBusy] = useState(false);
  const [connected, setConnected] = useState(false);
  const [onlineCount, setOnlineCount] = useState(0);
  const [secondsLeft, setSecondsLeft] = useState(0);

  const channelRef = useRef<RealtimeChannel | null>(null);
  const clockOffsetRef = useRef(0);
  const finalizeGuardRef = useRef<string | null>(null);

  const showError = useCallback((text: string) => {
    setIsError(true);
    setMsg(text);
  }, []);

  const showInfo = useCallback((text: string) => {
    setIsError(false);
    setMsg(text);
  }, []);

  const refreshState = useCallback(
    async (roomCode: string) => {
      try {
        const snapshot = await getRoomState(roomCode);
        const serverMs = new Date(snapshot.serverNow).getTime();
        if (!Number.isNaN(serverMs)) {
          clockOffsetRef.current = serverMs - Date.now();
        }
        setState(snapshot);
      } catch (err) {
        showError(err instanceof Error ? err.message : "Failed to sync room state");
      }
    },
    [showError]
  );

  // Initial auth + auto-rejoin from URL or sessionStorage
  useEffect(() => {
    let mounted = true;
    (async () => {
      try {
        const user = await ensureSignedIn();
        if (!mounted) return;
        setUserId(user.id);
        setReady(true);

        const params = new URLSearchParams(window.location.search);
        const savedCode = params.get("room") || window.sessionStorage.getItem("aa_room");
        if (savedCode && /^\d{6}$/.test(savedCode)) {
          setCodeInput(savedCode);
          setActiveCode(savedCode);
        }
      } catch (err) {
        if (!mounted) return;
        showError(
          err instanceof Error
            ? `Connection error: ${err.message}`
            : "Could not initialize Supabase Auth"
        );
      }
    })();
    return () => {
      mounted = false;
    };
  }, [showError]);

  // Subscribe ONLY to the active room's private Realtime Broadcast + Presence channel
  useEffect(() => {
    if (!activeCode || !userId || !ready) return;

    const supabase = getSupabaseBrowserClient();
    let cancelled = false;

    // Fetch authoritative DB state immediately so UI never waits on WebSocket handshake
    void refreshState(activeCode);

    void (async () => {
      try {
        await supabase.realtime.setAuth();
      } catch {
        // Continue with existing session token
      }
      if (cancelled) return;

      const channel = supabase.channel(`room:${activeCode}`, {
        config: {
          private: true,
          broadcast: { self: false },
          presence: { key: userId },
        },
      });

      channelRef.current = channel;

      channel
        .on("broadcast", { event: "state_changed" }, () => {
          void refreshState(activeCode);
        })
        .on("presence", { event: "sync" }, () => {
          const presences = channel.presenceState();
          setOnlineCount(Object.keys(presences).length);
        })
        .subscribe(async (status, err) => {
          if (status === "SUBSCRIBED") {
            setConnected(true);
            showInfo("");
            await channel.track({ userId, joinedAt: new Date().toISOString() });
            await refreshState(activeCode);
          } else if (status === "CHANNEL_ERROR" || status === "TIMED_OUT") {
            setConnected(false);
            showError(
              err?.message
                ? `Realtime error: ${err.message}`
                : "Realtime connection interrupted. Retrying..."
            );
          } else if (status === "CLOSED") {
            setConnected(false);
          }
        });
    })();

    // Reconnect sync on tab focus / network restore
    const handleOnline = () => void refreshState(activeCode);
    window.addEventListener("online", handleOnline);

    return () => {
      cancelled = true;
      window.removeEventListener("online", handleOnline);
      setConnected(false);
      setOnlineCount(0);
      if (channelRef.current) {
        void supabase.removeChannel(channelRef.current);
        channelRef.current = null;
      }
    };
  }, [activeCode, userId, ready, refreshState, showError, showInfo]);

  // Authoritative server-timestamp countdown + auto-finalize when deadline passes
  useEffect(() => {
    if (!state || state.status !== "live" || !state.lotEndsAt || !activeCode) {
      setSecondsLeft(0);
      return;
    }

    const endMs = new Date(state.lotEndsAt).getTime();
    const lotKey = `${activeCode}:${state.lot}:${state.lotEndsAt}`;

    const tick = () => {
      const serverNowApprox = Date.now() + clockOffsetRef.current;
      const remainingMs = Math.max(0, endMs - serverNowApprox);
      setSecondsLeft(Math.ceil(remainingMs / 1000));

      if (remainingMs <= 0 && finalizeGuardRef.current !== lotKey) {
        finalizeGuardRef.current = lotKey;
        void finalizeLot(activeCode).then((res) => {
          if (res.error) {
            finalizeGuardRef.current = null;
          } else {
            void refreshState(activeCode);
          }
        });
      }
    };

    tick();
    const id = window.setInterval(tick, 250);
    return () => window.clearInterval(id);
  }, [state, activeCode, refreshState]);

  const handleCreate = async () => {
    setBusy(true);
    showInfo("");
    try {
      const res = await createRoom(mode, true);
      if (res.error || !res.code) {
        showError(res.error || "Could not create room");
        return;
      }
      window.sessionStorage.setItem("aa_room", res.code);
      window.history.replaceState(null, "", `?room=${res.code}`);
      setActiveCode(res.code);
      setCodeInput(res.code);
    } finally {
      setBusy(false);
    }
  };

  const handleJoin = async () => {
    const trimmed = codeInput.trim();
    if (!/^\d{6}$/.test(trimmed)) {
      showError("Enter a valid 6-digit room code");
      return;
    }
    setBusy(true);
    showInfo("");
    try {
      const res = await joinRoom(trimmed);
      if (res.error || !res.code) {
        showError(res.error || "Could not join room");
        return;
      }
      window.sessionStorage.setItem("aa_room", res.code);
      window.history.replaceState(null, "", `?room=${res.code}`);
      setActiveCode(res.code);
    } finally {
      setBusy(false);
    }
  };

  const handlePick = async (teamId: string) => {
    if (!activeCode) return;
    setBusy(true);
    try {
      const res = await pickTeam(activeCode, teamId);
      if (res.error) showError(res.error);
      else showInfo(`Picked ${teamId}`);
      await refreshState(activeCode);
    } finally {
      setBusy(false);
    }
  };

  const handleStart = async () => {
    if (!activeCode) return;
    setBusy(true);
    try {
      const res = await startAuction(activeCode);
      if (res.error) showError(res.error);
      else showInfo("Auction started!");
      await refreshState(activeCode);
    } finally {
      setBusy(false);
    }
  };

  const handleBid = async () => {
    if (!activeCode || !state) return;
    setBusy(true);
    try {
      const res = await placeBid(activeCode, state.next);
      if (res.error) showError(res.error);
      else showInfo("");
      await refreshState(activeCode);
    } finally {
      setBusy(false);
    }
  };

  const handleEnd = async () => {
    if (!activeCode) return;
    setBusy(true);
    try {
      const res = await endAuction(activeCode);
      if (res.error) showError(res.error);
      await refreshState(activeCode);
    } finally {
      setBusy(false);
    }
  };

  const handleLeave = () => {
    window.sessionStorage.removeItem("aa_room");
    window.history.replaceState(null, "", "/");
    setActiveCode(null);
    setState(null);
    showInfo("");
  };

  const mineTeam = state?.teams.find((t) => t.id === state.mine) ?? null;

  return (
    <>
      <main>
        <div className="status-bar">
          <h1>Auction Arena</h1>
          <div className="row">
            {activeCode && (
              <span className="pill">
                <span className={`dot ${connected ? "" : "off"}`} />
                {connected ? `Live • ${onlineCount} online` : "Reconnecting..."}
              </span>
            )}
            {activeCode && (
              <button onClick={handleLeave} disabled={busy}>
                Leave room
              </button>
            )}
          </div>
        </div>

        {!state && (
          <div className="card">
            <p>
              Create a private auction room or join with a 6-digit code. All bids are validated
              atomically in PostgreSQL and synced via Supabase Realtime.
            </p>
            <div className="row">
              <select
                value={mode}
                onChange={(e) => setMode(e.target.value as AuctionMode)}
                aria-label="Auction mode"
              >
                <option value="mega">Mega Auction</option>
                <option value="replay_2027">2027 Replay</option>
              </select>
              <button className="go" onClick={handleCreate} disabled={!ready || busy}>
                Create room
              </button>
            </div>
            <div className="row" style={{ marginTop: 12 }}>
              <input
                value={codeInput}
                onChange={(e) => setCodeInput(e.target.value)}
                placeholder="6-digit room code"
                inputMode="numeric"
                maxLength={6}
              />
              <button onClick={handleJoin} disabled={!ready || busy}>
                Join room
              </button>
            </div>
          </div>
        )}

        <p className={`msg ${isError ? "err" : ""}`} role="status">
          {msg}
        </p>

        {state?.status === "waiting" && (
          <div className="card">
            <h2>
              Room {state.code} <small>({state.mode === "replay_2027" ? "2027 Replay" : "Mega Auction"})</small>
            </h2>
            <p>Pick your franchise. The host starts once two franchises are taken.</p>
          </div>
        )}

        {state?.status === "live" && state.player && (
          <div className="card">
            <p>
              <small>
                Lot {state.lot + 1} of {state.total}
                {state.last ? ` • ${state.last}` : ""}
              </small>
            </p>
            <h2>{state.player.name}</h2>
            <p>
              {state.player.role}, {state.player.overseas ? "Overseas" : "Indian"}, base ₹
              {state.player.base}L, {state.player.verified ? "rating" : "demo rating"}{" "}
              {state.player.rating}
            </p>
            <div className="price">₹{state.bid || state.player.base}L</div>
            <p>
              {state.leader ? `${state.leader} leads` : "No bids yet"} •{" "}
              <b>{secondsLeft}s left</b>
            </p>
          </div>
        )}

        {state?.status === "done" && state.results && (
          <div className="card">
            <h2>Final rankings</h2>
            <ol>
              {state.results.map((r) => (
                <li key={r.id} style={{ marginBottom: 8 }}>
                  <b>
                    {r.id}: {r.score}
                  </b>
                  <br />
                  <small>
                    Batting {r.batting}, bowling {r.bowling}, balance {r.balance}, depth {r.depth},
                    purse ₹{r.purse}L
                  </small>
                </li>
              ))}
            </ol>
          </div>
        )}

        {state && (
          <div className="grid">
            {state.teams.map((t) => (
              <button
                key={t.id}
                className={`team-btn ${t.isMine ? "mine" : ""}`}
                onClick={() => void handlePick(t.id)}
                disabled={busy || state.status !== "waiting" || (t.taken && !t.isMine)}
              >
                <b>
                  {t.id}
                  {t.isMine ? " (you)" : ""}
                </b>
                <br />
                <small>
                  ₹{t.purse}L • {t.squad.length} players
                </small>
              </button>
            ))}
          </div>
        )}

        {state?.isHost && state.status !== "done" && (
          <div className="row" style={{ marginTop: 14 }}>
            {state.status === "waiting" ? (
              <button className="go" onClick={() => void handleStart()} disabled={busy}>
                Start auction
              </button>
            ) : (
              <button onClick={() => void handleEnd()} disabled={busy}>
                End auction
              </button>
            )}
          </div>
        )}

        {mineTeam && (
          <div className="card" style={{ marginTop: 16 }}>
            <h3>Your squad ({mineTeam.id})</h3>
            {mineTeam.squad.length === 0 ? (
              <p>
                <small>No players bought yet.</small>
              </p>
            ) : (
              <ul>
                {mineTeam.squad.map((p) => (
                  <li key={p.id}>
                    {p.name}, {p.role}, ₹{p.price}L
                  </li>
                ))}
              </ul>
            )}
          </div>
        )}
      </main>

      {state?.status === "live" && state.mine && (
        <div id="dock">
          <button
            className="go"
            onClick={() => void handleBid()}
            disabled={busy || state.leader === state.mine || secondsLeft <= 0}
          >
            {state.leader === state.mine
              ? "You hold the highest bid"
              : `Bid ₹${state.next}L`}
          </button>
        </div>
      )}
    </>
  );
}
