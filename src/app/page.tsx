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
  listPublicRooms,
  pickTeam,
  placeBid,
  quickPlay,
  setRoomVisibility,
  startAuction,
} from "@/lib/auction-api";
import type {
  AuctionMode,
  MegaRulesInput,
  PublicRoomSummary,
  RoomState,
  TeamView,
} from "@/lib/types";

const DEFAULT_RULES = { minSquad: 18, maxSquad: 25, maxOverseas: 8, timerMs: 15000, extendMs: 5000 };
const RING_R = 54;
const RING_C = 2 * Math.PI * RING_R;

const TEAM_COLORS: Record<string, { bg: string; ink: string }> = {
  CSK: { bg: "#EAB308", ink: "#0A1330" },
  DC: { bg: "#2563EB", ink: "#F1F5FF" },
  GT: { bg: "#0F766E", ink: "#F1F5FF" },
  KKR: { bg: "#7E22CE", ink: "#F1F5FF" },
  LSG: { bg: "#0369A1", ink: "#F1F5FF" },
  MI: { bg: "#1D4ED8", ink: "#F1F5FF" },
  PBKS: { bg: "#9F1239", ink: "#F1F5FF" },
  RCB: { bg: "#B91C1C", ink: "#F1F5FF" },
  RR: { bg: "#BE185D", ink: "#F1F5FF" },
  SRH: { bg: "#F97316", ink: "#0A1330" },
};

function fmtL(n: number): string {
  return `₹${Number(n || 0).toLocaleString("en-IN")}L`;
}

function teamColor(id: string): { bg: string; ink: string } {
  return TEAM_COLORS[id] ?? { bg: "#334155", ink: "#F1F5FF" };
}

function TeamBadge({ id, size }: { id: string; size?: "sm" | "lg" }) {
  const c = teamColor(id);
  const cls = size === "sm" ? "badge badge-sm" : size === "lg" ? "badge badge-lg" : "badge";
  return (
    <span className={cls} style={{ backgroundColor: c.bg, color: c.ink }}>
      {id}
    </span>
  );
}

type TabKey = "auction" | "teams" | "squad";

export default function AuctionArenaPage() {
  const [ready, setReady] = useState(false);
  const [userId, setUserId] = useState<string | null>(null);
  const [mode, setMode] = useState<AuctionMode>("mega");
  const [isPrivate, setIsPrivate] = useState(true);
  const [hostName, setHostName] = useState("");
  const [showRulesEditor, setShowRulesEditor] = useState(false);
  const [ruleInputs, setRuleInputs] = useState({
    purse: 12000,
    minSquad: 18,
    maxSquad: 25,
    maxOverseas: 8,
    retentions: 0,
    timerSec: 15,
    extendSec: 5,
    under100: 5,
    under200: 10,
    under500: 20,
    over500: 25,
  });

  const [publicRooms, setPublicRooms] = useState<PublicRoomSummary[]>([]);
  const [codeInput, setCodeInput] = useState("");
  const [activeCode, setActiveCode] = useState<string | null>(null);
  const [state, setState] = useState<RoomState | null>(null);
  const [msg, setMsg] = useState("");
  const [msgKind, setMsgKind] = useState<"info" | "error">("info");
  const [busy, setBusy] = useState(false);
  const [connected, setConnected] = useState(false);
  const [connLabel, setConnLabel] = useState("Connecting");
  const [onlineCount, setOnlineCount] = useState(0);
  const [activeTab, setActiveTab] = useState<TabKey>("auction");
  const [copiedCode, setCopiedCode] = useState(false);
  const [copiedLink, setCopiedLink] = useState(false);
  const [confirmEnd, setConfirmEnd] = useState(false);
  const [pulseKey, setPulseKey] = useState(0);
  const [stampText, setStampText] = useState("");
  const [timerExpired, setTimerExpired] = useState(false);

  const channelRef = useRef<RealtimeChannel | null>(null);
  const clockOffsetRef = useRef(0);
  const finalizeGuardRef = useRef<string | null>(null);
  const prevLotRef = useRef<number | null>(null);
  const prevBidRef = useRef<number | null>(null);
  const prevLastRef = useRef<string | null>(null);
  const hasSnapshotRef = useRef(false);
  const confirmTimerRef = useRef<number | null>(null);
  const stampTimerRef = useRef<number | null>(null);
  const msgTimerRef = useRef<number | null>(null);

  const clockNumRef = useRef<HTMLDivElement | null>(null);
  const clockRingRef = useRef<SVGCircleElement | null>(null);
  const clockWrapRef = useRef<HTMLDivElement | null>(null);
  const dockSubRef = useRef<HTMLDivElement | null>(null);

  const showError = useCallback((text: string) => {
    if (msgTimerRef.current) {
      window.clearTimeout(msgTimerRef.current);
      msgTimerRef.current = null;
    }
    setMsgKind("error");
    setMsg(text);
  }, []);

  const showInfo = useCallback((text: string) => {
    if (msgTimerRef.current) {
      window.clearTimeout(msgTimerRef.current);
      msgTimerRef.current = null;
    }
    setMsgKind("info");
    setMsg(text);
    if (text) {
      msgTimerRef.current = window.setTimeout(() => {
        setMsg((cur) => (cur === text ? "" : cur));
      }, 3000);
    }
  }, []);

  const refreshLobbies = useCallback(async () => {
    try {
      const list = await listPublicRooms();
      setPublicRooms(list);
    } catch {
      // Quiet fallback before migration 0002 is applied
    }
  }, []);

  const refreshState = useCallback(
    async (roomCode: string) => {
      try {
        const snapshot = await getRoomState(roomCode);
        const serverMs = new Date(snapshot.serverNow).getTime();
        if (!Number.isNaN(serverMs)) {
          clockOffsetRef.current = serverMs - Date.now();
        }

        if (
          hasSnapshotRef.current &&
          snapshot.status === "live" &&
          snapshot.lot === prevLotRef.current &&
          snapshot.bid > (prevBidRef.current ?? 0)
        ) {
          setPulseKey((k) => k + 1);
        }

        if (
          hasSnapshotRef.current &&
          snapshot.last &&
          snapshot.last !== prevLastRef.current &&
          snapshot.last.startsWith("SOLD:")
        ) {
          setStampText(snapshot.last);
          if (stampTimerRef.current) window.clearTimeout(stampTimerRef.current);
          stampTimerRef.current = window.setTimeout(() => setStampText(""), 2200);
        }

        if (snapshot.status !== "live" || snapshot.lot !== prevLotRef.current) {
          setConfirmEnd(false);
          setTimerExpired(false);
          if (confirmTimerRef.current) {
            window.clearTimeout(confirmTimerRef.current);
            confirmTimerRef.current = null;
          }
        }

        prevLotRef.current = snapshot.lot;
        prevBidRef.current = snapshot.bid;
        prevLastRef.current = snapshot.last;
        hasSnapshotRef.current = true;
        setState(snapshot);
      } catch (err) {
        showError(err instanceof Error ? err.message : "Failed to sync room state");
      }
    },
    [showError]
  );

  useEffect(() => {
    const showDock = state?.status === "live" && !!state.mine;
    document.body.classList.toggle("has-dock", showDock);
    return () => {
      document.body.classList.remove("has-dock");
    };
  }, [state?.status, state?.mine]);

  // Initial auth + auto-rejoin from URL or sessionStorage
  useEffect(() => {
    let mounted = true;
    (async () => {
      try {
        const user = await ensureSignedIn();
        if (!mounted) return;
        setUserId(user.id);
        setReady(true);
        setConnLabel("Ready");

        const params = new URLSearchParams(window.location.search);
        const savedCode = params.get("room") || window.sessionStorage.getItem("aa_room");
        if (savedCode && /^\d{6}$/.test(savedCode)) {
          setCodeInput(savedCode);
          setActiveCode(savedCode);
        }
      } catch (err) {
        if (!mounted) return;
        setConnLabel("Offline");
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

  // Load public waiting rooms only while on Home (free-tier friendly)
  useEffect(() => {
    if (!ready || activeCode) return;
    void refreshLobbies();
    const id = window.setInterval(() => void refreshLobbies(), 15000);
    return () => window.clearInterval(id);
  }, [ready, activeCode, refreshLobbies]);

  // Subscribe ONLY to the active room's private Realtime Broadcast + Presence channel
  useEffect(() => {
    if (!activeCode || !userId || !ready) return;

    const supabase = getSupabaseBrowserClient();
    let cancelled = false;
    setConnLabel("Connecting");

    void refreshState(activeCode);

    void (async () => {
      try {
        await supabase.realtime.setAuth();
      } catch {
        // Continue with current session token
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
            setConnLabel("Live");
            showInfo("");
            await channel.track({ userId, joinedAt: new Date().toISOString() });
            await refreshState(activeCode);
          } else if (status === "CHANNEL_ERROR" || status === "TIMED_OUT") {
            setConnected(false);
            setConnLabel("Reconnecting");
            showError(
              err?.message
                ? `Realtime error: ${err.message}`
                : "Realtime connection interrupted. Retrying..."
            );
          } else if (status === "CLOSED") {
            setConnected(false);
            setConnLabel("Offline");
          }
        });
    })();

    const handleOnline = () => void refreshState(activeCode);
    window.addEventListener("online", handleOnline);

    return () => {
      cancelled = true;
      window.removeEventListener("online", handleOnline);
      setConnected(false);
      setOnlineCount(0);
      setConnLabel("Ready");
      if (channelRef.current) {
        void supabase.removeChannel(channelRef.current);
        channelRef.current = null;
      }
    };
  }, [activeCode, userId, ready, refreshState, showError, showInfo]);

  // Smooth server-authoritative countdown ring
  useEffect(() => {
    if (!state || state.status !== "live" || !state.lotEndsAt || !activeCode) {
      return;
    }

    const endMs = new Date(state.lotEndsAt).getTime();
    const lotKey = `${activeCode}:${state.lot}:${state.lotEndsAt}`;
    const leaderName = state.leader;
    const timerMs = state.rules?.timer ?? DEFAULT_RULES.timerMs;
    const extendMs = state.rules?.extend ?? DEFAULT_RULES.extendMs;

    const tick = () => {
      const serverNowApprox = Date.now() + clockOffsetRef.current;
      const remainingMs = Math.max(0, endMs - serverNowApprox);
      const secs = Math.ceil(remainingMs / 1000);
      const ratio = Math.max(0, Math.min(1, remainingMs / timerMs));
      const urgent = remainingMs > 0 && remainingMs <= extendMs;

      if (clockNumRef.current) clockNumRef.current.textContent = String(secs);
      if (clockRingRef.current) {
        clockRingRef.current.style.strokeDashoffset = (RING_C * (1 - ratio)).toFixed(2);
      }
      if (clockWrapRef.current) clockWrapRef.current.classList.toggle("is-urgent", urgent);
      if (dockSubRef.current) {
        dockSubRef.current.textContent = `${leaderName ? `${leaderName} · ` : ""}${secs}s left`;
      }

      if (remainingMs <= 0) {
        setTimerExpired(true);
        if (finalizeGuardRef.current !== lotKey) {
          finalizeGuardRef.current = lotKey;
          void finalizeLot(activeCode).then((res) => {
            if (res.error) finalizeGuardRef.current = null;
            else void refreshState(activeCode);
          });
        }
      } else {
        setTimerExpired(false);
      }
    };

    tick();
    const id = window.setInterval(tick, 100);
    return () => window.clearInterval(id);
  }, [state, activeCode, refreshState]);

  const enterRoomCode = (code: string) => {
    hasSnapshotRef.current = false;
    prevLotRef.current = null;
    prevBidRef.current = null;
    prevLastRef.current = null;
    finalizeGuardRef.current = null;
    setStampText("");
    setActiveTab("auction");
    window.sessionStorage.setItem("aa_room", code);
    window.history.replaceState(null, "", `?room=${code}`);
    setActiveCode(code);
    setCodeInput(code);
  };

  const buildMegaRules = (): MegaRulesInput => ({
    purse: Number(ruleInputs.purse),
    minSquad: Number(ruleInputs.minSquad),
    maxSquad: Number(ruleInputs.maxSquad),
    maxOverseas: Number(ruleInputs.maxOverseas),
    retentions: Number(ruleInputs.retentions),
    timerSec: Number(ruleInputs.timerSec),
    extendSec: Number(ruleInputs.extendSec),
    increments: {
      under100: Number(ruleInputs.under100),
      under200: Number(ruleInputs.under200),
      under500: Number(ruleInputs.under500),
      over500: Number(ruleInputs.over500),
    },
  });

  const handleCreate = async () => {
    setBusy(true);
    showInfo("");
    try {
      const res = await createRoom({
        mode,
        isPrivate,
        hostName,
        rules: mode === "mega" ? buildMegaRules() : null,
      });
      if (res.error || !res.code) {
        showError(res.error || "Could not create room");
        return;
      }
      enterRoomCode(res.code);
    } finally {
      setBusy(false);
    }
  };

  const handleQuickPlay = async () => {
    setBusy(true);
    showInfo("");
    try {
      const res = await quickPlay(mode, hostName);
      if (res.error || !res.code) {
        showError(res.error || "Could not find or create a public room");
        return;
      }
      enterRoomCode(res.code);
    } finally {
      setBusy(false);
    }
  };

  const handleJoinCode = async (targetCode: string) => {
    const trimmed = targetCode.trim();
    if (!/^\d{6}$/.test(trimmed)) {
      showError("Enter a valid 6-digit room code.");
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
      enterRoomCode(res.code);
    } finally {
      setBusy(false);
    }
  };

  const handleJoinSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    await handleJoinCode(codeInput);
  };

  const handleToggleVisibility = async () => {
    if (!activeCode || !state) return;
    setBusy(true);
    try {
      const nextPrivate = !(state.isPrivate ?? true);
      const res = await setRoomVisibility(activeCode, nextPrivate);
      if (res.error) showError(res.error);
      else showInfo(nextPrivate ? "Room is now private" : "Room is now public");
      await refreshState(activeCode);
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
      else showInfo("Auction started");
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

  const handleEndClick = async () => {
    if (!activeCode) return;
    if (!confirmEnd) {
      setConfirmEnd(true);
      if (confirmTimerRef.current) window.clearTimeout(confirmTimerRef.current);
      confirmTimerRef.current = window.setTimeout(() => setConfirmEnd(false), 3500);
      return;
    }
    setConfirmEnd(false);
    setBusy(true);
    try {
      const res = await endAuction(activeCode);
      if (res.error) showError(res.error);
      await refreshState(activeCode);
    } finally {
      setBusy(false);
    }
  };

  const copyText = async (text: string, onDone: () => void) => {
    try {
      await navigator.clipboard.writeText(text);
      onDone();
    } catch {
      try {
        const ta = document.createElement("textarea");
        ta.value = text;
        ta.setAttribute("readonly", "");
        ta.style.position = "fixed";
        ta.style.opacity = "0";
        document.body.appendChild(ta);
        ta.select();
        document.execCommand("copy");
        document.body.removeChild(ta);
        onDone();
      } catch {
        showError(`Copy failed: ${text}`);
      }
    }
  };

  const handleLeave = () => {
    window.sessionStorage.removeItem("aa_room");
    window.history.replaceState(null, "", "/");
    hasSnapshotRef.current = false;
    prevLotRef.current = null;
    prevBidRef.current = null;
    prevLastRef.current = null;
    finalizeGuardRef.current = null;
    setStampText("");
    setConfirmEnd(false);
    setActiveTab("auction");
    setActiveCode(null);
    setState(null);
    showInfo("");
  };

  const activeRules = state?.rules ?? {
    purse: 12000,
    minSquad: DEFAULT_RULES.minSquad,
    maxSquad: DEFAULT_RULES.maxSquad,
    maxOverseas: DEFAULT_RULES.maxOverseas,
    retentions: 0,
    minBase: 30,
    timer: DEFAULT_RULES.timerMs,
    extend: DEFAULT_RULES.extendMs,
    increments: { under100: 5, under200: 10, under500: 20, over500: 25 },
    isCustom: true,
    label: "Custom rules (not official IPL rules)",
  };

  const mineTeam: TeamView | null = state?.teams.find((t) => t.id === state.mine) ?? null;
  const takenCount = state?.teams.filter((t) => t.taken).length ?? 0;
  const connState = activeCode
    ? connected
      ? "ok"
      : connLabel === "Offline"
        ? "err"
        : "idle"
    : connLabel === "Offline"
      ? "err"
      : ready
        ? "ok"
        : "idle";

  const statusText = activeCode
    ? connected
      ? `Live · ${onlineCount} online`
      : connLabel
    : connLabel;

  const isLeaderMine = !!(state?.leader && state.mine && state.leader === state.mine);
  const currentPrice = state ? state.bid || state.player?.base || 0 : 0;
  const resultsList = state?.results ?? [];
  const awardsList = state?.awards ?? [];
  const maxScore = Math.max(100, ...resultsList.map((row) => Number(row.score) || 0));

  const updateRule = (key: keyof typeof ruleInputs, value: string) => {
    setRuleInputs((prev) => ({ ...prev, [key]: Number(value) }));
  };

  return (
    <>
      <header className="topbar">
        <button
          type="button"
          className="brand"
          onClick={() => {
            if (state) handleLeave();
          }}
          aria-label="Auction Arena Home"
        >
          <span className="brand-bar" aria-hidden="true" />
          <span className="brand-name">Auction Arena</span>
        </button>
        <div className="topbar-right">
          <span className="conn" data-state={connState}>
            <span className="conn-dot" aria-hidden="true" />
            <span>{statusText}</span>
          </span>
          {state && <span className="room-chip num">ROOM {state.code}</span>}
        </div>
      </header>

      {msg && (
        <div className="feedback" data-kind={msgKind} role="status" aria-live="polite">
          {msg}
        </div>
      )}

      <main>
        {!state && (
          <section className="home">
            <div className="hero">
              <div className="hero-tag">Live Multiplayer Auction</div>
              <h1>
                Build your squad. <span className="accent">Own the auction.</span>
              </h1>
              <p className="hero-sub">
                Ten franchises compete lot by lot with transactional PostgreSQL bid validation,
                private Realtime sync, and live clock extensions.
              </p>

              <div className="entry-band">
                <div className="entry-create">
                  <span className="kicker">Host or Quick Play</span>
                  <div className="entry-opts">
                    <div className="seg-group" role="group" aria-label="Auction mode">
                      <button
                        type="button"
                        className="seg-btn"
                        aria-pressed={mode === "mega"}
                        onClick={() => setMode("mega")}
                      >
                        Mega (Demo)
                      </button>
                      <button
                        type="button"
                        className="seg-btn"
                        aria-pressed={mode === "replay_2027"}
                        onClick={() => setMode("replay_2027")}
                      >
                        IPL 2027 (Real)
                      </button>
                    </div>
                    <div className="seg-group" role="group" aria-label="Room visibility">
                      <button
                        type="button"
                        className="seg-btn"
                        aria-pressed={isPrivate}
                        onClick={() => setIsPrivate(true)}
                      >
                        Private
                      </button>
                      <button
                        type="button"
                        className="seg-btn"
                        aria-pressed={!isPrivate}
                        onClick={() => setIsPrivate(false)}
                      >
                        Public
                      </button>
                    </div>
                    <input
                      type="text"
                      className="entry-name-input"
                      maxLength={24}
                      placeholder="Your label (optional)"
                      aria-label="Your display label"
                      value={hostName}
                      onChange={(e) => setHostName(e.target.value)}
                    />
                  </div>
                  <div className="entry-cta-row">
                    <button
                      type="button"
                      className="btn-primary"
                      onClick={() => void handleCreate()}
                      disabled={!ready || busy}
                    >
                      Create room
                    </button>
                    <button
                      type="button"
                      onClick={() => void handleQuickPlay()}
                      disabled={!ready || busy}
                    >
                      Quick Play
                    </button>
                  </div>

                  {mode === "mega" ? (
                    <div className="rules-box">
                      <div className="rules-head">
                        <span className="kicker">Custom rules (not official IPL rules)</span>
                        <button
                          type="button"
                          className="btn-ghost"
                          style={{ minHeight: 36, padding: "0 10px", fontSize: 11 }}
                          onClick={() => setShowRulesEditor((v) => !v)}
                        >
                          {showRulesEditor ? "Hide" : "Edit"}
                        </button>
                      </div>
                      {showRulesEditor && (
                        <div className="rules-grid">
                          <div className="rule-field">
                            <label htmlFor="r-purse">Purse (L)</label>
                            <input
                              id="r-purse"
                              type="number"
                              min={1000}
                              max={50000}
                              value={ruleInputs.purse}
                              onChange={(e) => updateRule("purse", e.target.value)}
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-min">Min squad</label>
                            <input
                              id="r-min"
                              type="number"
                              min={1}
                              max={30}
                              value={ruleInputs.minSquad}
                              onChange={(e) => updateRule("minSquad", e.target.value)}
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-max">Max squad</label>
                            <input
                              id="r-max"
                              type="number"
                              min={2}
                              max={35}
                              value={ruleInputs.maxSquad}
                              onChange={(e) => updateRule("maxSquad", e.target.value)}
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-os">Max OS</label>
                            <input
                              id="r-os"
                              type="number"
                              min={0}
                              max={35}
                              value={ruleInputs.maxOverseas}
                              onChange={(e) => updateRule("maxOverseas", e.target.value)}
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-ret">Retentions</label>
                            <input
                              id="r-ret"
                              type="number"
                              min={0}
                              max={10}
                              value={ruleInputs.retentions}
                              onChange={(e) => updateRule("retentions", e.target.value)}
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-timer">Timer (s)</label>
                            <input
                              id="r-timer"
                              type="number"
                              min={5}
                              max={60}
                              value={ruleInputs.timerSec}
                              onChange={(e) => updateRule("timerSec", e.target.value)}
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-ext">Extend (s)</label>
                            <input
                              id="r-ext"
                              type="number"
                              min={0}
                              max={15}
                              value={ruleInputs.extendSec}
                              onChange={(e) => updateRule("extendSec", e.target.value)}
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-i100">Inc &lt;100L</label>
                            <input
                              id="r-i100"
                              type="number"
                              min={1}
                              max={200}
                              value={ruleInputs.under100}
                              onChange={(e) => updateRule("under100", e.target.value)}
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-i200">Inc &lt;200L</label>
                            <input
                              id="r-i200"
                              type="number"
                              min={1}
                              max={200}
                              value={ruleInputs.under200}
                              onChange={(e) => updateRule("under200", e.target.value)}
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-i500">Inc &lt;500L</label>
                            <input
                              id="r-i500"
                              type="number"
                              min={1}
                              max={200}
                              value={ruleInputs.under500}
                              onChange={(e) => updateRule("under500", e.target.value)}
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-iover">Inc 500L+</label>
                            <input
                              id="r-iover"
                              type="number"
                              min={1}
                              max={200}
                              value={ruleInputs.over500}
                              onChange={(e) => updateRule("over500", e.target.value)}
                            />
                          </div>
                        </div>
                      )}
                    </div>
                  ) : (
                    <div className="data-note">
                      <strong>Official IPL 2027 pre-auction state</strong> — all 10 retained/traded
                      squads (181 players) &amp; all 295 eligible pool players from{" "}
                      <code>iplt20.com/auction/2027</code>. Ratings &amp; recent form use open
                      Cricsheet IPL data (ODC-By, 2025/2026 recent window). Zero auction sold prices
                      are preloaded.
                    </div>
                  )}
                </div>

                <form className="entry-join" onSubmit={(e) => void handleJoinSubmit(e)} noValidate>
                  <label className="kicker" htmlFor="code-input">
                    Have a 6-digit code?
                  </label>
                  <div className="join-row">
                    <input
                      id="code-input"
                      type="text"
                      inputMode="numeric"
                      autoComplete="one-time-code"
                      maxLength={6}
                      placeholder="000000"
                      value={codeInput}
                      onChange={(e) => setCodeInput(e.target.value)}
                    />
                    <button type="submit" disabled={!ready || busy}>
                      Join with code
                    </button>
                  </div>
                </form>
              </div>
            </div>

            <div className="lobbies-wrap" aria-label="Public waiting rooms">
              <div className="lobbies-head">
                <h2>Public waiting rooms</h2>
                <div className="entry-opts">
                  <span className="kicker num">{publicRooms.length} open</span>
                  <button
                    type="button"
                    className="btn-ghost"
                    style={{ minHeight: 36, padding: "0 10px", fontSize: 11 }}
                    onClick={() => void refreshLobbies()}
                    disabled={!ready}
                  >
                    Refresh
                  </button>
                </div>
              </div>
              {publicRooms.length === 0 ? (
                <p className="lobby-empty">
                  No public waiting rooms right now. Use Quick Play to start one.
                </p>
              ) : (
                <ul className="lobby-list">
                  {publicRooms.map((rm) => (
                    <li key={rm.code} className="lobby-row">
                      <span className="lobby-row-code num">{rm.code}</span>
                      <span className="lobby-row-mode">
                        {rm.mode === "replay_2027" ? "IPL 2027" : "Mega"}
                      </span>
                      <span className="lobby-row-host">Host: {rm.hostName}</span>
                      <span className="lobby-row-free num">
                        {rm.free} / {rm.total} free
                      </span>
                      <button
                        type="button"
                        onClick={() => void handleJoinCode(rm.code)}
                        disabled={busy}
                      >
                        Join
                      </button>
                    </li>
                  ))}
                </ul>
              )}
            </div>

            <div className="spec-strip">
              <div className="spec-inner">
                <div className="spec-cell">
                  <div className="kicker">Mega default purse</div>
                  <div className="spec-val is-price num">₹12,000L</div>
                </div>
                <div className="spec-cell">
                  <div className="kicker">IPL 2027 total purse</div>
                  <div className="spec-val is-price num">₹13,000L</div>
                </div>
                <div className="spec-cell">
                  <div className="kicker">Franchises</div>
                  <div className="spec-val num">10</div>
                </div>
                <div className="spec-cell">
                  <div className="kicker">Score weights</div>
                  <div className="spec-val num">20/20/20/25/10/5</div>
                </div>
              </div>
            </div>
          </section>
        )}

        {state?.status === "waiting" && (
          <section className="lobby">
            <div className="lobby-head">
              <div className="lobby-code-block">
                <div className="entry-opts">
                  <span className="kicker">Waiting room · {activeRules.label}</span>
                  <span className={`vis-tag ${state.isPrivate === false ? "is-public" : ""}`}>
                    {state.isPrivate === false ? "Public" : "Private"}
                  </span>
                </div>
                <div className="lobby-code-row">
                  <h1 className="room-code num">{state.code}</h1>
                  <button
                    type="button"
                    onClick={() =>
                      void copyText(state.code, () => {
                        setCopiedCode(true);
                        window.setTimeout(() => setCopiedCode(false), 1800);
                      })
                    }
                  >
                    {copiedCode ? "Copied" : "Copy code"}
                  </button>
                  <button
                    type="button"
                    onClick={() =>
                      void copyText(
                        `${window.location.origin}${window.location.pathname}?room=${encodeURIComponent(state.code)}`,
                        () => {
                          setCopiedLink(true);
                          window.setTimeout(() => setCopiedLink(false), 1800);
                        }
                      )
                    }
                  >
                    {copiedLink ? "Link copied" : "Copy invite link"}
                  </button>
                  {state.isHost && (
                    <button
                      type="button"
                      className="btn-ghost"
                      onClick={() => void handleToggleVisibility()}
                      disabled={busy}
                    >
                      {state.isPrivate === false ? "Make private" : "Make public"}
                    </button>
                  )}
                </div>
              </div>
              <div className="lobby-meta">
                <span className="kicker">
                  {state.isHost ? "You are host" : `Host: ${state.hostName || "Host"}`}
                </span>
                <div className="lobby-count num">{takenCount} / 10 Franchises</div>
              </div>
            </div>

            <div className="lobby-section-head">
              <h2>Select your franchise</h2>
              <span className="kicker">Click an open tile to claim or switch</span>
            </div>

            <div className="tile-grid">
              {state.teams.map((t) => {
                const c = teamColor(t.id);
                const isTakenOther = t.taken && !t.isMine;
                const statusLabel = t.isMine ? "Your pick" : isTakenOther ? "Taken" : "Open";
                return (
                  <button
                    key={t.id}
                    type="button"
                    className={`tile ${t.isMine ? "is-mine" : isTakenOther ? "is-taken" : ""}`}
                    style={{ borderTopColor: c.bg }}
                    onClick={() => void handlePick(t.id)}
                    disabled={busy || isTakenOther}
                    aria-pressed={t.isMine}
                  >
                    <div className="tile-top">
                      <TeamBadge id={t.id} size="lg" />
                      <span className="tile-status">{statusLabel}</span>
                    </div>
                    <div className="tile-bottom">
                      <div className="tile-purse num">{fmtL(t.purse)}</div>
                      <div className="tile-sub num">
                        {t.squad.length} / {activeRules.maxSquad} players
                      </div>
                    </div>
                  </button>
                );
              })}
            </div>

            <div className="lobby-actions">
              {state.isHost ? (
                <>
                  <span className="kicker">
                    {takenCount < 2
                      ? "Need at least 2 franchises to start"
                      : "Ready to open Lot 1"}
                  </span>
                  <div className="entry-cta-row">
                    <button type="button" className="btn-ghost" onClick={handleLeave} disabled={busy}>
                      Exit room
                    </button>
                    <button
                      type="button"
                      className="btn-primary"
                      onClick={() => void handleStart()}
                      disabled={busy || takenCount < 2}
                    >
                      Start auction
                    </button>
                  </div>
                </>
              ) : (
                <>
                  <span className="kicker">
                    {mineTeam
                      ? `Picked ${mineTeam.id} · Waiting for host to start`
                      : "Pick a franchise to enter the auction"}
                  </span>
                  <button type="button" className="btn-ghost" onClick={handleLeave} disabled={busy}>
                    Exit room
                  </button>
                </>
              )}
            </div>
          </section>
        )}

        {state?.status === "live" && (
          <section>
            <div className="ticker">
              <span className="live-pill">Live</span>
              <span className="ticker-lot num">
                Lot {state.lot + 1} / {state.total}
              </span>
              <span className="ticker-sep" aria-hidden="true" />
              <span
                className={`ticker-last ${state.last?.startsWith("SOLD:") ? "is-sold" : ""}`}
              >
                {state.last || "Opening lot on the block"}
              </span>
            </div>

            <div className="mobile-tabs" role="tablist" aria-label="Auction panels">
              <button
                type="button"
                className="tab-btn"
                role="tab"
                aria-selected={activeTab === "auction"}
                onClick={() => setActiveTab("auction")}
              >
                Auction
              </button>
              <button
                type="button"
                className="tab-btn"
                role="tab"
                aria-selected={activeTab === "teams"}
                onClick={() => setActiveTab("teams")}
              >
                Teams
              </button>
              <button
                type="button"
                className="tab-btn"
                role="tab"
                aria-selected={activeTab === "squad"}
                onClick={() => setActiveTab("squad")}
              >
                My Squad{mineTeam ? ` (${mineTeam.squad.length})` : ""}
              </button>
            </div>

            <div className="arena" data-tab={activeTab}>
              <aside className="col col-teams" aria-label="Franchise purses">
                <div className="col-head">
                  <h2>Teams</h2>
                  <span className="kicker">10 Franchises</span>
                </div>
                <ul className="team-list">
                  {state.teams.map((t) => {
                    const c = teamColor(t.id);
                    const isLead = t.id === state.leader;
                    const osCount = t.squad.filter((x) => x.overseas).length;
                    return (
                      <li
                        key={t.id}
                        className={`team-row ${isLead ? "is-leader" : ""} ${t.isMine ? "is-mine" : ""}`}
                        style={{ borderLeftColor: c.bg }}
                      >
                        <div className="team-row-left">
                          <TeamBadge id={t.id} size="sm" />
                          <div className="team-row-meta">
                            <div className="team-row-tags">
                              {isLead && <span className="tag-lead">Lead</span>}
                              {t.isMine && <span className="tag-you">You</span>}
                              {!isLead && !t.isMine && <span>{t.taken ? "Active" : "Open"}</span>}
                            </div>
                            <div className="team-row-counts num">
                              {t.squad.length}/{activeRules.maxSquad} · {osCount} OS
                            </div>
                          </div>
                        </div>
                        <div className="team-row-purse num">{fmtL(t.purse)}</div>
                      </li>
                    );
                  })}
                </ul>
              </aside>

              <div className="stage" aria-label="Current lot">
                {stampText && (
                  <div className="stamp" aria-live="assertive">
                    <div className="stamp-frame">
                      <div className="stamp-word">SOLD</div>
                      <div className="stamp-sub">{stampText.replace(/^SOLD:\s*/, "")}</div>
                    </div>
                  </div>
                )}

                <div className="stage-player">
                  {state.player && (
                    <>
                      <div className="player-top-meta">
                        <span className="role-tag">{state.player.role}</span>
                        <span className="player-flag">
                          {state.player.nationality || (state.player.overseas ? "Overseas" : "Indian")}
                        </span>
                        <span className="player-flag num">Lot #{state.lot + 1}</span>
                      </div>
                      <h1 className="player-name">{state.player.name}</h1>
                      <div className="player-specs">
                        <div className="player-spec">
                          <span className="kicker">Base price</span>
                          <span className="player-spec-val is-price num">
                            {fmtL(state.player.base)}
                          </span>
                        </div>
                        <div className="player-spec">
                          <span className="kicker">
                            {state.player.rating === null
                              ? "Stats rating"
                              : state.player.verified
                                ? "Role rating"
                                : "Demo rating"}
                          </span>
                          <span className="player-spec-val num">
                            {state.player.rating === null
                              ? "No stats"
                              : `${state.player.rating}${typeof state.player.confidence === "number" && state.player.verified ? ` (${Math.round(state.player.confidence * 100)}%)` : ""}`}
                          </span>
                        </div>
                        {typeof state.player.stats?.recentFormIndex === "number" && (
                          <div className="player-spec">
                            <span className="kicker">Form (2025/26)</span>
                            <span className="player-spec-val num">
                              {Math.round(state.player.stats.recentFormIndex)}
                            </span>
                          </div>
                        )}
                      </div>
                    </>
                  )}
                </div>

                <div className="bid-stage">
                  <div className="bid-hero">
                    <span className="kicker">{state.leader ? "Current bid" : "Opening base"}</span>
                    <div
                      key={`bid-${state.lot}-${pulseKey}`}
                      className={`bid-price ${pulseKey > 0 ? "is-pulse" : ""}`}
                    >
                      {fmtL(currentPrice)}
                    </div>
                    <div className="leader-strip">
                      {state.leader ? (
                        <>
                          <TeamBadge id={state.leader} />
                          <span className="leader-value is-active">{state.leader} leads</span>
                        </>
                      ) : (
                        <span className="leader-value">No bids yet</span>
                      )}
                    </div>
                  </div>

                  <div className="clock-wrap" ref={clockWrapRef} aria-label="Countdown timer">
                    <svg className="clock-svg" viewBox="0 0 128 128" aria-hidden="true">
                      <circle className="clock-track" cx="64" cy="64" r={RING_R} />
                      <circle
                        ref={clockRingRef}
                        className="clock-progress"
                        cx="64"
                        cy="64"
                        r={RING_R}
                        strokeDasharray={RING_C.toFixed(2)}
                        strokeDashoffset="0"
                      />
                    </svg>
                    <div className="clock-center">
                      <div className="clock-num" ref={clockNumRef}>
                        {Math.ceil(activeRules.timer / 1000)}
                      </div>
                      <div className="clock-unit">sec</div>
                    </div>
                  </div>
                </div>

                <div className="stage-actions">
                  <button
                    type="button"
                    className="btn-primary bid-btn-desktop"
                    onClick={() => void handleBid()}
                    disabled={busy || !mineTeam || isLeaderMine || timerExpired}
                  >
                    {!mineTeam
                      ? "No franchise selected"
                      : isLeaderMine
                        ? "You hold the highest bid"
                        : timerExpired
                          ? "Closing lot..."
                          : `Bid ${fmtL(state.next)}`}
                  </button>
                  <div className="stage-action-meta">
                    <span className="num">
                      {mineTeam ? `Your purse: ${fmtL(mineTeam.purse)}` : "Spectating"}
                      {state.leader ? ` · Next increment ${fmtL(state.next - state.bid)}` : ""}
                    </span>
                    {state.isHost && (
                      <button
                        type="button"
                        className="btn-danger"
                        onClick={() => void handleEndClick()}
                        disabled={busy}
                      >
                        {confirmEnd ? "Confirm end auction" : "End auction"}
                      </button>
                    )}
                  </div>
                </div>
              </div>

              <aside className="col col-squad" aria-label="My squad">
                <div className="col-head">
                  <h2>My Squad</h2>
                  {mineTeam && <TeamBadge id={mineTeam.id} size="sm" />}
                </div>
                {!mineTeam ? (
                  <p className="empty-note">
                    Pick a franchise in the lobby to track your purse and buys.
                  </p>
                ) : (
                  <>
                    <div className="squad-summary">
                      <div className="squad-team-head">
                        <span className="kicker">Remaining purse</span>
                        <div className="squad-purse num">{fmtL(mineTeam.purse)}</div>
                      </div>
                      <div className="squad-stats-row">
                        <div className="squad-stat">
                          <div className="kicker">Squad</div>
                          <div className="squad-stat-val num">
                            {mineTeam.squad.length} / {activeRules.maxSquad}
                          </div>
                        </div>
                        <div className="squad-stat">
                          <div className="kicker">Overseas</div>
                          <div className="squad-stat-val num">
                            {mineTeam.squad.filter((x) => x.overseas).length} /{" "}
                            {activeRules.maxOverseas}
                          </div>
                        </div>
                      </div>
                      <div className="role-counts">
                        {(["BAT", "BOWL", "AR", "WK"] as const).map((role) => (
                          <div key={role} className="role-count-cell">
                            <strong className="num">
                              {mineTeam.squad.filter((x) => x.role === role).length}
                            </strong>
                            {role}
                          </div>
                        ))}
                      </div>
                    </div>
                    {mineTeam.squad.length === 0 ? (
                      <p className="empty-note">
                        No players bought yet. Stay inside your ₹
                        {activeRules.minSquad * activeRules.minBase}L minimum reserve rule.
                      </p>
                    ) : (
                      <ul className="squad-list">
                        {mineTeam.squad.map((x) => (
                          <li key={x.id} className="squad-item">
                            <div>
                              <div className="squad-item-name">{x.name}</div>
                              <div className="squad-item-meta">
                                {x.role} · {x.overseas ? "Overseas" : "Indian"}
                                {x.isRetained ? " · Retained" : ""}
                              </div>
                            </div>
                            <div className="squad-item-price num">{fmtL(x.price)}</div>
                          </li>
                        ))}
                      </ul>
                    )}
                  </>
                )}
              </aside>
            </div>
          </section>
        )}

        {state?.status === "done" && state.results && (
          <section className="results">
            <div className="results-head">
              <div>
                <span className="kicker">Room {state.code} · Auction complete</span>
                <h1>Final standings</h1>
              </div>
              <div className="results-actions">
                <button
                  type="button"
                  className="btn-primary"
                  onClick={() => void handleCreate()}
                  disabled={busy}
                >
                  New room
                </button>
                <button type="button" className="btn-ghost" onClick={handleLeave}>
                  Home
                </button>
              </div>
            </div>

            <div className="podium">
              {resultsList.slice(0, 3).map((r, i) => {
                const podClass = i === 0 ? "is-first" : i === 1 ? "is-second" : "is-third";
                const c = teamColor(r.id);
                return (
                  <article
                    key={r.id}
                    className={`pod-step ${podClass}`}
                    style={i === 0 ? undefined : { borderTopColor: c.bg }}
                  >
                    <div className="pod-rank-row">
                      <span className="pod-rank num">#{i + 1}</span>
                      {i === 0 && <span className="pod-winner-tag">Winner</span>}
                    </div>
                    <div>
                      <TeamBadge id={r.id} size="lg" />
                    </div>
                    <div>
                      <div className="kicker">Total score</div>
                      <div className="pod-score num">{r.score}</div>
                    </div>
                    <div className="pod-metrics num">
                      <span>
                        BAT <strong>{r.batting}</strong>
                      </span>
                      <span>
                        BOWL <strong>{r.bowling}</strong>
                      </span>
                      <span>
                        FORM <strong>{r.recentForm ?? "-"}</strong>
                      </span>
                      <span>
                        BAL <strong>{r.balance}</strong>
                      </span>
                      <span>
                        DEP <strong>{r.depth}</strong>
                      </span>
                      <span>
                        VAL <strong>{r.value ?? "-"}</strong>
                      </span>
                    </div>
                    <div className="kicker num">
                      Conf: {r.confidence ?? 100}% · Purse left: {fmtL(r.purse)}
                    </div>
                  </article>
                );
              })}
            </div>

            {awardsList.length > 0 && (
              <>
                <h2 className="ranking-title">Awards</h2>
                <div className="awards-grid">
                  {awardsList.map((a) => (
                    <article key={a.key} className="award-cell">
                      <div className="award-head">
                        <span className="kicker">{a.title}</span>
                        {a.teamId ? <TeamBadge id={a.teamId} size="sm" /> : <span className="kicker">N/A</span>}
                      </div>
                      <div className="award-detail">{a.detail}</div>
                    </article>
                  ))}
                </div>
              </>
            )}

            <h2 className="ranking-title">Full ranking</h2>
            <div className="rank-list" role="table" aria-label="Full franchise ranking">
              <div className="rank-row is-head" role="row">
                <div>Rk</div>
                <div>Team</div>
                <div>Score</div>
                <div className="col-hide-sm" style={{ textAlign: "right" }}>Bat</div>
                <div className="col-hide-sm" style={{ textAlign: "right" }}>Bowl</div>
                <div className="col-hide-sm" style={{ textAlign: "right" }}>Form</div>
                <div className="col-hide-sm" style={{ textAlign: "right" }}>Bal</div>
                <div className="col-hide-sm" style={{ textAlign: "right" }}>Dep</div>
                <div className="col-hide-sm" style={{ textAlign: "right" }}>Val</div>
                <div className="col-hide-sm" style={{ textAlign: "right" }}>Conf</div>
                <div style={{ textAlign: "right" }}>Purse</div>
              </div>
              {resultsList.map((r, i) => {
                const pct = Math.max(0, Math.min(100, (Number(r.score) / maxScore) * 100));
                return (
                  <div key={r.id} className={`rank-row ${i === 0 ? "is-winner" : ""}`}>
                    <div className="rank-pos num">{i + 1}</div>
                    <div>
                      <TeamBadge id={r.id} size="sm" />
                    </div>
                    <div className="rank-score-cell">
                      <div className="rank-score-top">
                        <span className="rank-score-num num">{r.score}</span>
                        <span className="kicker">pts</span>
                      </div>
                      <div className="bar-track" aria-hidden="true">
                        <div className="bar-fill" style={{ width: `${pct.toFixed(1)}%` }} />
                      </div>
                    </div>
                    <div className="rank-sub num col-hide-sm">{r.batting}</div>
                    <div className="rank-sub num col-hide-sm">{r.bowling}</div>
                    <div className="rank-sub num col-hide-sm">{r.recentForm ?? "-"}</div>
                    <div className="rank-sub num col-hide-sm">{r.balance}</div>
                    <div className="rank-sub num col-hide-sm">{r.depth}</div>
                    <div className="rank-sub num col-hide-sm">{r.value ?? "-"}</div>
                    <div className="rank-sub num col-hide-sm">{r.confidence ?? 100}%</div>
                    <div className="rank-purse num">{fmtL(r.purse)}</div>
                    {r.explanation && r.explanation.length > 0 && (
                      <div className="rank-explain">{r.explanation.join(" · ")}</div>
                    )}
                  </div>
                );
              })}
            </div>

            {mineTeam && mineTeam.squad.length > 0 && (
              <div className="results-squad">
                <h2>
                  Your squad ({mineTeam.id} · {mineTeam.squad.length} players)
                </h2>
                <ul className="results-squad-grid">
                  {mineTeam.squad.map((x) => (
                    <li key={x.id}>
                      <div>
                        <div className="squad-item-name">{x.name}</div>
                        <div className="squad-item-meta">
                          {x.role} · {x.overseas ? "OS" : "IND"}
                        </div>
                      </div>
                      <span className="squad-item-price num">{fmtL(x.price)}</span>
                    </li>
                  ))}
                </ul>
              </div>
            )}
          </section>
        )}
      </main>

      {state?.status === "live" && mineTeam && (
        <div className="dock">
          <div className="dock-info">
            <div className="dock-price num">{fmtL(currentPrice)}</div>
            <div className="dock-sub num" ref={dockSubRef}>
              --
            </div>
          </div>
          <button
            type="button"
            className="btn-primary dock-btn"
            onClick={() => void handleBid()}
            disabled={busy || isLeaderMine || timerExpired}
          >
            {isLeaderMine
              ? "Highest bid"
              : timerExpired
                ? "Closing..."
                : `Bid ${fmtL(state.next)}`}
          </button>
        </div>
      )}
    </>
  );
}
