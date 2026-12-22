"use client";

import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import type { RealtimeChannel } from "@supabase/supabase-js";
import { getSupabaseBrowserClient } from "@/lib/supabase";
import {
  createRoom,
  endAuction,
  ensureSignedIn,
  finalizeLot,
  getChatMessages,
  getProfile,
  getRoomState,
  joinRoom,
  kickMember,
  leaveRoom,
  listPublicRooms,
  markNotInterested,
  pauseAuction,
  pickTeam,
  placeBid,
  quickPlay,
  rematchRoom,
  resumeAuction,
  sendChatMessage,
  setProfileName,
  setReady,
  setRoomVisibility,
  skipLot,
  startAuction,
  transferHost,
} from "@/lib/auction-api";
import {
  ALLOWED_TIMER_OPTIONS,
  RULE_PRESETS,
  formatMoney,
  validateDisplayName,
  validateRoomName,
  type RulePresetKey,
} from "@/lib/format";
import {
  loadSoundSettings,
  playBidSound,
  playSoldSound,
  playTickSound,
  playUnsoldSound,
  saveSoundSettings,
  unlockAudio,
  vibrateLight,
  type SoundSettings,
} from "@/lib/sound";
import { computeSquadNeeds } from "@/lib/analytics";
import { ErrorBoundary } from "@/components/ErrorBoundary";
import { ChatPanel } from "@/components/ChatPanel";
import { ResultsView } from "@/components/ResultsView";
import type {
  AuctionMode,
  ChatMessage,
  MegaRulesInput,
  PublicRoomSummary,
  RoomState,
  TeamView,
} from "@/lib/types";

const RING_R = 54;
const RING_C = 2 * Math.PI * RING_R;
const NAME_STORAGE_KEY = "aa_display_name";
const SHORTLIST_KEY_PREFIX = "aa_shortlist_";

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

type MobileTab = "auction" | "teams" | "squad" | "chat";
type RightTab = "squad" | "chat" | "sets";

function AuctionArenaInner() {
  // Identity & auth
  const [authReady, setAuthReady] = useState(false);
  const [userId, setUserId] = useState<string | null>(null);
  const [displayName, setDisplayName] = useState<string | null>(null);
  const [nameDraft, setNameDraft] = useState("");
  const [nameErr, setNameErr] = useState("");
  const [editingName, setEditingName] = useState(false);

  // Home / creation form
  const [mode, setMode] = useState<AuctionMode>("replay_2027");
  const [roomNameInput, setRoomNameInput] = useState("Weekend IPL Auction");
  const [isPrivate, setIsPrivate] = useState(true);
  const [preset, setPreset] = useState<RulePresetKey>("classic");
  const [timerSec, setTimerSec] = useState<number>(15);
  const [extendSec, setExtendSec] = useState<number>(5);
  const [showRulesEditor, setShowRulesEditor] = useState(false);
  const [ruleInputs, setRuleInputs] = useState({
    purse: 12000,
    minSquad: 18,
    maxSquad: 25,
    maxOverseas: 8,
    retentions: 0,
    minBase: 30,
    under100: 5,
    under200: 10,
    under500: 20,
    over500: 25,
  });

  // Lobbies & room state
  const [publicRooms, setPublicRooms] = useState<PublicRoomSummary[]>([]);
  const [codeInput, setCodeInput] = useState("");
  const [activeCode, setActiveCode] = useState<string | null>(null);
  const [loadingRoom, setLoadingRoom] = useState(false);
  const [state, setState] = useState<RoomState | null>(null);
  const [messages, setMessages] = useState<ChatMessage[]>([]);
  const [unreadChat, setUnreadChat] = useState(0);
  const [floatingReactions, setFloatingReactions] = useState<{ id: number; symbol: string }[]>([]);
  const [kickedMsg, setKickedMsg] = useState("");

  // UI feedback & tabs
  const [msg, setMsg] = useState("");
  const [msgKind, setMsgKind] = useState<"info" | "error">("info");
  const [busy, setBusy] = useState(false);
  const [connected, setConnected] = useState(false);
  const [isOffline, setIsOffline] = useState(false);
  const [connLabel, setConnLabel] = useState("Connecting");
  const [onlineCount, setOnlineCount] = useState(0);
  const [mobileTab, setMobileTab] = useState<MobileTab>("auction");
  const [rightTab, setRightTab] = useState<RightTab>("squad");
  const [copiedCode, setCopiedCode] = useState(false);
  const [copiedLink, setCopiedLink] = useState(false);
  const [confirmEnd, setConfirmEnd] = useState(false);
  const [pulseKey, setPulseKey] = useState(0);
  const [stampText, setStampText] = useState("");
  const [timerExpired, setTimerExpired] = useState(false);
  const [liveAnnounce, setLiveAnnounce] = useState("");
  const [salesFilter, setSalesFilter] = useState("ALL");
  const [setFilter, setSetFilter] = useState("ALL");

  // Shortlist (per-room localStorage)
  const [shortlist, setShortlist] = useState<number[]>([]);

  // Sound settings
  const [sound, setSound] = useState<SoundSettings>({ muted: false, volume: 0.35 });

  // Refs
  const channelRef = useRef<RealtimeChannel | null>(null);
  const clockOffsetRef = useRef(0);
  const finalizeGuardRef = useRef<string | null>(null);
  const finalizeRetryTimerRef = useRef<number | null>(null);
  const refreshDebounceRef = useRef<number | null>(null);
  const prevLotRef = useRef<number | null>(null);
  const prevBidRef = useRef<number | null>(null);
  const prevLastRef = useRef<string | null>(null);
  const hasSnapshotRef = useRef(false);
  const lastTickSecRef = useRef<number | null>(null);
  const reactionIdRef = useRef(0);
  const confirmTimerRef = useRef<number | null>(null);
  const stampTimerRef = useRef<number | null>(null);
  const msgTimerRef = useRef<number | null>(null);
  const soundRef = useRef<SoundSettings>(sound);
  const mobileTabRef = useRef<MobileTab>(mobileTab);
  const rightTabRef = useRef<RightTab>(rightTab);

  const clockNumRef = useRef<HTMLDivElement | null>(null);
  const clockRingRef = useRef<SVGCircleElement | null>(null);
  const clockWrapRef = useRef<HTMLDivElement | null>(null);
  const dockSubRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => { soundRef.current = sound; }, [sound]);
  useEffect(() => { mobileTabRef.current = mobileTab; }, [mobileTab]);
  useEffect(() => { rightTabRef.current = rightTab; }, [rightTab]);

  // Load sound settings & offline listener
  useEffect(() => {
    setSound(loadSoundSettings());
    setIsOffline(typeof navigator !== "undefined" ? !navigator.onLine : false);
    const onOffline = () => setIsOffline(true);
    const onOnline = () => setIsOffline(false);
    const onGesture = () => unlockAudio();
    window.addEventListener("offline", onOffline);
    window.addEventListener("online", onOnline);
    window.addEventListener("pointerdown", onGesture, { once: true });
    window.addEventListener("keydown", onGesture, { once: true });
    return () => {
      window.removeEventListener("offline", onOffline);
      window.removeEventListener("online", onOnline);
      window.removeEventListener("pointerdown", onGesture);
      window.removeEventListener("keydown", onGesture);
    };
  }, []);

  // Load shortlist for active room
  useEffect(() => {
    if (!activeCode) {
      setShortlist([]);
      return;
    }
    try {
      const raw = window.localStorage.getItem(`${SHORTLIST_KEY_PREFIX}${activeCode}`);
      setShortlist(raw ? (JSON.parse(raw) as number[]) : []);
    } catch {
      setShortlist([]);
    }
  }, [activeCode]);

  const toggleShortlist = (playerId: number) => {
    if (!activeCode) return;
    setShortlist((prev) => {
      const next = prev.includes(playerId)
        ? prev.filter((x) => x !== playerId)
        : [...prev, playerId];
      try {
        window.localStorage.setItem(`${SHORTLIST_KEY_PREFIX}${activeCode}`, JSON.stringify(next));
      } catch {
        // ignore storage error
      }
      return next;
    });
  };

  const updateSound = (patch: Partial<SoundSettings>) => {
    unlockAudio();
    setSound((prev) => {
      const next = { ...prev, ...patch };
      saveSoundSettings(next);
      return next;
    });
  };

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
      // ignore if offline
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
          playBidSound(soundRef.current);
          setLiveAnnounce(
            `${snapshot.leader || "Bid"} at ${formatMoney(snapshot.bid)} for ${snapshot.player?.name || "player"}`
          );
        }

        if (
          hasSnapshotRef.current &&
          snapshot.last &&
          snapshot.last !== prevLastRef.current
        ) {
          if (snapshot.last.startsWith("SOLD:")) {
            setStampText(snapshot.last);
            playSoldSound(soundRef.current);
            setLiveAnnounce(snapshot.last);
            if (stampTimerRef.current) window.clearTimeout(stampTimerRef.current);
            stampTimerRef.current = window.setTimeout(() => setStampText(""), 2200);
          } else if (snapshot.last.startsWith("UNSOLD:")) {
            playUnsoldSound(soundRef.current);
            setLiveAnnounce(snapshot.last);
          }
        }

        if (snapshot.status !== "live" || snapshot.lot !== prevLotRef.current) {
          setConfirmEnd(false);
          setTimerExpired(false);
          lastTickSecRef.current = null;
          finalizeGuardRef.current = null;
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
        setLoadingRoom(false);
      } catch (err) {
        setLoadingRoom(false);
        const e = err as Error & { kicked?: boolean };
        if (e?.kicked) {
          setKickedMsg(e.message);
          window.sessionStorage.removeItem("aa_room");
          setActiveCode(null);
          setState(null);
          return;
        }
        showError(e?.message || "Failed to sync room state");
      }
    },
    [showError]
  );

  // Debounced refresh so bursts of Realtime triggers coalesce into 1 fetch
  const scheduleRefresh = useCallback(
    (roomCode: string) => {
      if (refreshDebounceRef.current) window.clearTimeout(refreshDebounceRef.current);
      refreshDebounceRef.current = window.setTimeout(() => {
        void refreshState(roomCode);
      }, 90);
    },
    [refreshState]
  );

  useEffect(() => {
    const showDock = state?.status === "live" && !!state.mine && state.myRole !== "spectator";
    document.body.classList.toggle("has-dock", showDock);
    return () => {
      document.body.classList.remove("has-dock");
    };
  }, [state?.status, state?.mine, state?.myRole]);

  // Initial auth + restore profile name + auto-rejoin room
  useEffect(() => {
    let mounted = true;
    (async () => {
      try {
        const user = await ensureSignedIn();
        if (!mounted) return;
        setUserId(user.id);

        let restoredName: string | null = null;
        try {
          const prof = await getProfile();
          restoredName = prof.displayName;
        } catch {
          // If migration 0004 not run yet, fall back to localStorage
        }
        if (!restoredName) {
          const local = window.localStorage.getItem(NAME_STORAGE_KEY);
          if (local && !validateDisplayName(local)) {
            restoredName = local.trim();
            void setProfileName(restoredName);
          }
        }
        if (restoredName) {
          setDisplayName(restoredName);
          setNameDraft(restoredName);
          window.localStorage.setItem(NAME_STORAGE_KEY, restoredName);
        }

        setAuthReady(true);
        setConnLabel("Ready");

        const params = new URLSearchParams(window.location.search);
        const savedCode = params.get("room") || window.sessionStorage.getItem("aa_room");
        if (savedCode && /^\d{6}$/.test(savedCode)) {
          setCodeInput(savedCode);
          setActiveCode(savedCode);
          setLoadingRoom(true);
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

  // Load public waiting rooms on Home
  useEffect(() => {
    if (!authReady || !displayName || activeCode) return;
    void refreshLobbies();
    const id = window.setInterval(() => void refreshLobbies(), 15000);
    return () => window.clearInterval(id);
  }, [authReady, displayName, activeCode, refreshLobbies]);

  // Single private Realtime subscription per room (state patches + chat patches + reactions + Presence)
  useEffect(() => {
    if (!activeCode || !userId || !authReady) return;

    const supabase = getSupabaseBrowserClient();
    let cancelled = false;
    setConnLabel("Connecting");

    void refreshState(activeCode);
    void getChatMessages(activeCode, 100)
      .then((list) => {
        if (!cancelled) setMessages(list);
      })
      .catch(() => {});

    void (async () => {
      try {
        await supabase.realtime.setAuth();
      } catch {
        // continue with session token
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
          scheduleRefresh(activeCode);
        })
        .on("broadcast", { event: "chat_message" }, (evt) => {
          const payload = evt.payload as { replaced?: boolean; message?: ChatMessage } | undefined;
          const incoming = payload?.message;
          if (!incoming) return;
          setMessages((prev) => {
            if (payload?.replaced) {
              const idx = prev.findIndex((m) => m.id === incoming.id);
              if (idx >= 0) {
                const copy = [...prev];
                copy[idx] = incoming;
                return copy;
              }
            }
            if (prev.some((m) => m.id === incoming.id)) return prev;
            return [...prev.slice(-99), incoming];
          });
          if (mobileTabRef.current !== "chat" && rightTabRef.current !== "chat") {
            setUnreadChat((c) => c + 1);
          }
        })
        .on("broadcast", { event: "reaction" }, (evt) => {
          const symbol = String((evt.payload as { symbol?: string } | undefined)?.symbol || "");
          if (!symbol) return;
          const id = ++reactionIdRef.current;
          setFloatingReactions((prev) => [...prev.slice(-6), { id, symbol }]);
          window.setTimeout(() => {
            setFloatingReactions((prev) => prev.filter((r) => r.id !== id));
          }, 1900);
        })
        .on("presence", { event: "sync" }, () => {
          const presences = channel.presenceState();
          setOnlineCount(Object.keys(presences).length);
        })
        .subscribe(async (status, err) => {
          if (status === "SUBSCRIBED") {
            setConnected(true);
            setConnLabel("Connected");
            showInfo("");
            await channel.track({ userId, joinedAt: new Date().toISOString() });
            scheduleRefresh(activeCode);
          } else if (status === "CHANNEL_ERROR" || status === "TIMED_OUT") {
            setConnected(false);
            setConnLabel("Reconnecting");
            showError(
              err?.message
                ? `Realtime error: ${err.message}`
                : "Realtime connection interrupted. Reconnecting..."
            );
          } else if (status === "CLOSED") {
            setConnected(false);
            setConnLabel("Offline");
          }
        });
    })();

    const handleOnline = () => {
      scheduleRefresh(activeCode);
      void getChatMessages(activeCode, 100)
        .then((list) => setMessages(list))
        .catch(() => {});
    };
    window.addEventListener("online", handleOnline);

    return () => {
      cancelled = true;
      window.removeEventListener("online", handleOnline);
      setConnected(false);
      setOnlineCount(0);
      setConnLabel("Ready");
      if (refreshDebounceRef.current) window.clearTimeout(refreshDebounceRef.current);
      if (finalizeRetryTimerRef.current) window.clearTimeout(finalizeRetryTimerRef.current);
      if (channelRef.current) {
        void supabase.removeChannel(channelRef.current);
        channelRef.current = null;
      }
    };
  }, [activeCode, userId, authReady, refreshState, scheduleRefresh, showError, showInfo]);

  // Server-authoritative countdown ring + FIXED still_open retry (no more stuck at 0s!)
  useEffect(() => {
    if (!state || state.status !== "live" || !activeCode) return;

    if (state.isPaused) {
      const pausedSecs = Math.ceil((state.pausedRemainingMs ?? 0) / 1000);
      if (clockNumRef.current) clockNumRef.current.textContent = String(pausedSecs);
      if (clockWrapRef.current) clockWrapRef.current.classList.add("is-paused");
      if (dockSubRef.current) dockSubRef.current.textContent = "PAUSED";
      return;
    }

    if (!state.lotEndsAt) return;
    if (clockWrapRef.current) clockWrapRef.current.classList.remove("is-paused");

    const endMs = new Date(state.lotEndsAt).getTime();
    const lotKey = `${activeCode}:${state.lot}:${state.lotEndsAt}`;
    const timerMs = state.rules?.timer ?? 15000;
    const extendMs = state.rules?.extend ?? 5000;
    const leaderName = state.leader;

    const attemptFinalize = () => {
      if (finalizeGuardRef.current === lotKey) return;
      finalizeGuardRef.current = lotKey;
      void finalizeLot(activeCode).then((res) => {
        if (res.status === "still_open") {
          // Client clock slightly ahead of server: reset guard and retry after 500ms!
          finalizeGuardRef.current = null;
          if (finalizeRetryTimerRef.current) window.clearTimeout(finalizeRetryTimerRef.current);
          finalizeRetryTimerRef.current = window.setTimeout(attemptFinalize, 500);
          return;
        }
        if (res.error) {
          finalizeGuardRef.current = null;
          return;
        }
        void refreshState(activeCode);
      });
    };

    const tick = () => {
      const serverNowApprox = Date.now() + clockOffsetRef.current;
      const remainingMs = Math.max(0, endMs - serverNowApprox);
      const secs = Math.ceil(remainingMs / 1000);
      const ratio = Math.max(0, Math.min(1, remainingMs / timerMs));
      const urgent = remainingMs > 0 && remainingMs <= Math.max(3000, extendMs);

      if (clockNumRef.current) clockNumRef.current.textContent = String(secs);
      if (clockRingRef.current) {
        clockRingRef.current.style.strokeDashoffset = (RING_C * (1 - ratio)).toFixed(2);
      }
      if (clockWrapRef.current) clockWrapRef.current.classList.toggle("is-urgent", urgent);
      if (dockSubRef.current) {
        dockSubRef.current.textContent = `${leaderName ? `${leaderName} · ` : ""}${secs}s left`;
      }

      // Soft tick for final 3 seconds
      if (secs > 0 && secs <= 3 && lastTickSecRef.current !== secs) {
        lastTickSecRef.current = secs;
        playTickSound(soundRef.current);
      }

      if (remainingMs <= 0) {
        setTimerExpired(true);
        attemptFinalize();
      } else {
        setTimerExpired(false);
      }
    };

    tick();
    const id = window.setInterval(tick, 100);
    return () => {
      window.clearInterval(id);
      if (finalizeRetryTimerRef.current) {
        window.clearTimeout(finalizeRetryTimerRef.current);
        finalizeRetryTimerRef.current = null;
      }
    };
  }, [state, activeCode, refreshState]);

  const handleSaveName = async (e: React.FormEvent) => {
    e.preventDefault();
    unlockAudio();
    const err = validateDisplayName(nameDraft);
    if (err) {
      setNameErr(err);
      return;
    }
    setBusy(true);
    setNameErr("");
    try {
      const res = await setProfileName(nameDraft.trim());
      if (res.error) {
        setNameErr(res.error);
        return;
      }
      const saved = res.displayName || nameDraft.trim();
      setDisplayName(saved);
      setEditingName(false);
      window.localStorage.setItem(NAME_STORAGE_KEY, saved);
      if (activeCode) scheduleRefresh(activeCode);
    } finally {
      setBusy(false);
    }
  };

  const applyPreset = (key: RulePresetKey) => {
    setPreset(key);
    const p = RULE_PRESETS[key].rules;
    setTimerSec(p.timerSec ?? 15);
    setExtendSec(p.extendSec ?? 5);
    setRuleInputs({
      purse: p.purse ?? 12000,
      minSquad: p.minSquad ?? 18,
      maxSquad: p.maxSquad ?? 25,
      maxOverseas: p.maxOverseas ?? 8,
      retentions: p.retentions ?? 0,
      minBase: p.minBase ?? 30,
      under100: p.increments?.under100 ?? 5,
      under200: p.increments?.under200 ?? 10,
      under500: p.increments?.under500 ?? 20,
      over500: p.increments?.over500 ?? 25,
    });
  };

  const buildRulesPayload = (): MegaRulesInput =>
    mode === "replay_2027"
      ? { timerSec, extendSec }
      : {
          purse: Number(ruleInputs.purse),
          minSquad: Number(ruleInputs.minSquad),
          maxSquad: Number(ruleInputs.maxSquad),
          maxOverseas: Number(ruleInputs.maxOverseas),
          retentions: Number(ruleInputs.retentions),
          minBase: Number(ruleInputs.minBase),
          timerSec,
          extendSec,
          increments: {
            under100: Number(ruleInputs.under100),
            under200: Number(ruleInputs.under200),
            under500: Number(ruleInputs.under500),
            over500: Number(ruleInputs.over500),
          },
        };

  const enterRoomCode = (code: string) => {
    setKickedMsg("");
    hasSnapshotRef.current = false;
    prevLotRef.current = null;
    prevBidRef.current = null;
    prevLastRef.current = null;
    finalizeGuardRef.current = null;
    setStampText("");
    setMessages([]);
    setUnreadChat(0);
    setMobileTab("auction");
    setRightTab("squad");
    setLoadingRoom(true);
    window.sessionStorage.setItem("aa_room", code);
    window.history.replaceState(null, "", `?room=${code}`);
    setActiveCode(code);
    setCodeInput(code);
  };

  const handleCreate = async () => {
    unlockAudio();
    const roomErr = validateRoomName(roomNameInput);
    if (roomErr) {
      showError(roomErr);
      return;
    }
    setBusy(true);
    showInfo("");
    try {
      const res = await createRoom({
        mode,
        isPrivate,
        hostName: displayName || undefined,
        roomName: roomNameInput.trim(),
        preset: mode === "mega" ? preset : "custom",
        rules: buildRulesPayload(),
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
    unlockAudio();
    setBusy(true);
    showInfo("");
    try {
      const res = await quickPlay(mode, displayName || undefined);
      if (res.error || !res.code) {
        showError(res.error || "Could not find or create a public room");
        return;
      }
      enterRoomCode(res.code);
    } finally {
      setBusy(false);
    }
  };

  const handleJoinCode = async (targetCode: string, asSpectator = false) => {
    unlockAudio();
    const trimmed = targetCode.trim();
    if (!/^\d{6}$/.test(trimmed)) {
      showError("Enter a valid 6-digit room code.");
      return;
    }
    setBusy(true);
    showInfo("");
    try {
      const res = await joinRoom(trimmed, asSpectator);
      if (res.error || !res.code) {
        showError(res.error || "Could not join room");
        return;
      }
      enterRoomCode(res.code);
    } finally {
      setBusy(false);
    }
  };

  const handleLeave = async () => {
    if (activeCode) {
      try {
        await leaveRoom(activeCode);
      } catch {
        // ignore network error on leave
      }
    }
    window.sessionStorage.removeItem("aa_room");
    window.history.replaceState(null, "", "/");
    hasSnapshotRef.current = false;
    prevLotRef.current = null;
    prevBidRef.current = null;
    prevLastRef.current = null;
    finalizeGuardRef.current = null;
    setStampText("");
    setConfirmEnd(false);
    setMessages([]);
    setUnreadChat(0);
    setMobileTab("auction");
    setActiveCode(null);
    setState(null);
    showInfo("");
  };

  const handleBid = async () => {
    unlockAudio();
    if (!activeCode || !state) return;
    vibrateLight(18);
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

  const handlePass = async () => {
    if (!activeCode) return;
    setBusy(true);
    try {
      const res = await markNotInterested(activeCode);
      if (res.error) showError(res.error);
      else showInfo(res.closed ? res.message || "Lot closed" : "Marked Not interested for this lot");
      await refreshState(activeCode);
    } finally {
      setBusy(false);
    }
  };

  const handleKick = async (targetUserId: string, name: string) => {
    if (!activeCode) return;
    setBusy(true);
    try {
      const res = await kickMember(activeCode, targetUserId, false);
      if (res.requiresConfirm) {
        const ok = window.confirm(res.error || `${name} is leading the bid. Kick anyway?`);
        if (ok) {
          const res2 = await kickMember(activeCode, targetUserId, true);
          if (res2.error) showError(res2.error);
          else showInfo(`Removed ${name}`);
        }
      } else if (res.error) {
        showError(res.error);
      } else {
        showInfo(`Removed ${name}`);
      }
      await refreshState(activeCode);
    } finally {
      setBusy(false);
    }
  };

  const handleSendChat = async (text: string): Promise<string | null> => {
    if (!activeCode) return "Not in a room.";
    const res = await sendChatMessage(activeCode, text);
    if (res.error) return res.error;
    // Sync latest messages quickly
    const list = await getChatMessages(activeCode, 100);
    setMessages(list);
    return null;
  };

  const handleReact = (symbol: string) => {
    unlockAudio();
    const id = ++reactionIdRef.current;
    setFloatingReactions((prev) => [...prev.slice(-6), { id, symbol }]);
    window.setTimeout(() => {
      setFloatingReactions((prev) => prev.filter((r) => r.id !== id));
    }, 1900);
    const ch = channelRef.current;
    if (ch) {
      void ch.send({ type: "broadcast", event: "reaction", payload: { symbol } });
    }
  };

  const handleRematch = async () => {
    if (!activeCode) return;
    setBusy(true);
    try {
      const res = await rematchRoom(activeCode);
      if (res.error || !res.code) showError(res.error || "Could not create rematch");
      else enterRoomCode(res.code);
    } finally {
      setBusy(false);
    }
  };

  const copyText = async (text: string, onDone: () => void) => {
    try {
      await navigator.clipboard.writeText(text);
      onDone();
    } catch {
      window.prompt("Copy text:", text);
    }
  };

  const activeRules = state?.rules ?? {
    purse: 12000,
    minSquad: 18,
    maxSquad: 25,
    maxOverseas: 8,
    retentions: 0,
    minBase: 30,
    timer: 15000,
    extend: 5000,
    increments: { under100: 5, under200: 10, under500: 20, over500: 25 },
    isCustom: true,
    label: "Custom rules (not official IPL rules)",
  };

  const mineTeam: TeamView | null = useMemo(
    () => state?.teams.find((t) => t.id === state.mine) ?? null,
    [state]
  );

  const squadNeeds = useMemo(
    () => (mineTeam ? computeSquadNeeds(mineTeam, activeRules) : null),
    [mineTeam, activeRules]
  );

  const optedOutSet = useMemo(
    () => new Set(state?.optedOutTeams ?? []),
    [state?.optedOutTeams]
  );

  const isMyTeamOptedOut = !!(mineTeam && optedOutSet.has(mineTeam.id));
  const isLeaderMine = !!(state?.leader && state.mine && state.leader === state.mine);
  const isSpectator = state?.myRole === "spectator";
  const takenCount = state?.teams.filter((t) => t.taken).length ?? 0;
  const allSeatedReady =
    takenCount >= 2 && (state?.teams.filter((t) => t.taken).every((t) => t.isReady) ?? false);
  const currentPrice = state ? state.bid || state.player?.base || 0 : 0;
  const isPlayerStarred = !!(state?.player && shortlist.includes(state.player.id));

  const filteredSales = useMemo(() => {
    const list = state?.salesLog ?? [];
    return salesFilter === "ALL" ? list : list.filter((s) => s.teamId === salesFilter);
  }, [state?.salesLog, salesFilter]);

  const upcomingSets = useMemo(() => {
    const list = state?.playerSets ?? [];
    if (!state) return list;
    const after = list.filter((s) => s.startIndex + s.count > state.lot);
    return setFilter === "ALL" ? after : after.filter((s) => s.role === setFilter);
  }, [state, setFilter]);

  const connState = isOffline
    ? "err"
    : activeCode
      ? connected
        ? "ok"
        : connLabel === "Offline"
          ? "err"
          : "idle"
      : authReady
        ? "ok"
        : "idle";

  const statusText = isOffline
    ? "Offline"
    : activeCode
      ? connected
        ? `Connected · ${onlineCount}`
        : connLabel
      : connLabel;

  const canBid =
    !busy &&
    !isSpectator &&
    !!mineTeam &&
    !state?.isPaused &&
    !isLeaderMine &&
    !isMyTeamOptedOut &&
    !timerExpired;

  // Name gate on first visit or edit
  if (authReady && (!displayName || editingName)) {
    return (
      <>
        <header className="topbar">
          <div className="brand">
            <span className="brand-bar" aria-hidden="true" />
            <span className="brand-name">Auction Arena</span>
          </div>
          <span className="conn" data-state={connState}>
            <span className="conn-dot" aria-hidden="true" />
            <span>{statusText}</span>
          </span>
        </header>
        <main className="gate-wrap">
          <div className="gate-box">
            <span className="kicker">Player identity</span>
            <h1>{displayName ? "Change your name" : "Enter the auction"}</h1>
            <p style={{ color: "var(--muted)", margin: 0, fontSize: 14 }}>
              Pick a display name (2–20 characters) shown next to your franchise in lobbies, bids,
              chat, and final rankings.
            </p>
            <form className="gate-form" onSubmit={(e) => void handleSaveName(e)}>
              <input
                type="text"
                maxLength={20}
                autoFocus
                placeholder="e.g. Sriram"
                aria-label="Display name"
                value={nameDraft}
                onChange={(e) => setNameDraft(e.target.value)}
              />
              {nameErr && (
                <div className="chat-err" role="alert" style={{ padding: 0 }}>
                  {nameErr}
                </div>
              )}
              <div className="entry-cta-row">
                <button type="submit" className="btn-primary" disabled={busy}>
                  {displayName ? "Save name" : "Continue"}
                </button>
                {displayName && (
                  <button type="button" className="btn-ghost" onClick={() => setEditingName(false)}>
                    Cancel
                  </button>
                )}
              </div>
            </form>
          </div>
        </main>
      </>
    );
  }

  return (
    <>
      <div className="sr-only" aria-live="assertive" style={{ position: "absolute", width: 1, height: 1, overflow: "hidden" }}>
        {liveAnnounce}
      </div>

      <header className="topbar">
        <button
          type="button"
          className="brand"
          onClick={() => {
            if (state) void handleLeave();
          }}
          aria-label="Auction Arena Home"
        >
          <span className="brand-bar" aria-hidden="true" />
          <span className="brand-name">Auction Arena</span>
        </button>
        <div className="topbar-right">
          <div className="sound-ctl">
            <button
              type="button"
              className="btn-ghost btn-sm"
              onClick={() => updateSound({ muted: !sound.muted })}
              aria-label={sound.muted ? "Unmute sound" : "Mute sound"}
            >
              {sound.muted ? "Muted" : "Sound"}
            </button>
            <input
              type="range"
              min={0}
              max={1}
              step={0.05}
              value={sound.volume}
              onChange={(e) => updateSound({ volume: Number(e.target.value), muted: false })}
              className="sound-slider"
              aria-label="Volume"
            />
          </div>
          {displayName && (
            <button
              type="button"
              className="name-chip"
              onClick={() => {
                setNameDraft(displayName);
                setNameErr("");
                setEditingName(true);
              }}
              title="Change display name"
            >
              {displayName}
            </button>
          )}
          <span className="conn" data-state={connState}>
            <span className="conn-dot" aria-hidden="true" />
            <span>{statusText}</span>
          </span>
          {state && <span className="room-chip num">ROOM {state.code}</span>}
        </div>
      </header>

      {isOffline && (
        <div className="banner-offline" role="alert">
          You are offline — actions will resume and sync automatically when your connection returns.
        </div>
      )}

      {(msg || kickedMsg) && (
        <div
          className="feedback"
          data-kind={kickedMsg ? "error" : msgKind}
          role="status"
          aria-live="polite"
        >
          {kickedMsg || msg}
        </div>
      )}

      <main>
        {loadingRoom && !state && (
          <div className="lobby">
            <div className="skeleton-line" />
            <div className="skeleton-line short" />
            <div className="skeleton-line" />
          </div>
        )}

        {!state && !loadingRoom && (
          <section className="home">
            <div className="hero">
              <div className="hero-tag">Live Multiplayer Auction</div>
              <h1>
                Build your squad. <span className="accent">Own the auction.</span>
              </h1>
              <p className="hero-sub">
                Compete with friends anywhere with server-authoritative PostgreSQL bidding, real IPL
                2027 pre-auction squads, a 1,017-player real Mega pool, live chat, and instant sync.
              </p>

              <div className="entry-band">
                <div className="entry-create">
                  <span className="kicker">Host or Quick Play</span>
                  <div className="entry-opts">
                    <input
                      type="text"
                      className="entry-name-input"
                      maxLength={30}
                      placeholder="Lobby name (3-30 chars)"
                      aria-label="Lobby name"
                      value={roomNameInput}
                      onChange={(e) => setRoomNameInput(e.target.value)}
                    />
                    <div className="seg-group" role="group" aria-label="Auction mode">
                      <button
                        type="button"
                        className="seg-btn"
                        aria-pressed={mode === "replay_2027"}
                        onClick={() => setMode("replay_2027")}
                      >
                        IPL 2027 (Real)
                      </button>
                      <button
                        type="button"
                        className="seg-btn"
                        aria-pressed={mode === "mega"}
                        onClick={() => setMode("mega")}
                      >
                        Mega (Real 1,017)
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
                  </div>

                  <div className="entry-opts">
                    <span className="kicker">Lot timer:</span>
                    <div className="seg-group" role="group" aria-label="Lot timer seconds">
                      {ALLOWED_TIMER_OPTIONS.map((sec) => (
                        <button
                          key={sec}
                          type="button"
                          className="seg-btn num"
                          aria-pressed={timerSec === sec}
                          onClick={() => setTimerSec(sec)}
                        >
                          {sec}s
                        </button>
                      ))}
                    </div>
                    <label className="kicker" htmlFor="ext-input">
                      Extend:
                    </label>
                    <input
                      id="ext-input"
                      type="number"
                      min={0}
                      max={15}
                      value={extendSec}
                      onChange={(e) => setExtendSec(Number(e.target.value))}
                      style={{ width: 68, minHeight: 44 }}
                    />
                  </div>

                  {mode === "mega" ? (
                    <div className="rules-box">
                      <div className="rules-head">
                        <span className="kicker">Custom rules (not official IPL rules)</span>
                        <div className="entry-opts">
                          {(Object.keys(RULE_PRESETS) as RulePresetKey[]).map((key) => (
                            <button
                              key={key}
                              type="button"
                              className={`seg-btn ${preset === key ? "" : "btn-ghost"}`}
                              style={{ minHeight: 36, border: "1px solid var(--line-strong)" }}
                              aria-pressed={preset === key}
                              onClick={() => applyPreset(key)}
                            >
                              {RULE_PRESETS[key].label}
                            </button>
                          ))}
                          <button
                            type="button"
                            className="btn-ghost btn-sm"
                            onClick={() => setShowRulesEditor((v) => !v)}
                          >
                            {showRulesEditor ? "Hide" : "Edit"}
                          </button>
                        </div>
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
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, purse: Number(e.target.value) }))
                              }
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
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, minSquad: Number(e.target.value) }))
                              }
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
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, maxSquad: Number(e.target.value) }))
                              }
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
                              onChange={(e) =>
                                setRuleInputs((p) => ({
                                  ...p,
                                  maxOverseas: Number(e.target.value),
                                }))
                              }
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-i100">Inc &lt;1 Cr (L)</label>
                            <input
                              id="r-i100"
                              type="number"
                              min={1}
                              max={200}
                              value={ruleInputs.under100}
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, under100: Number(e.target.value) }))
                              }
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-i200">Inc &lt;2 Cr (L)</label>
                            <input
                              id="r-i200"
                              type="number"
                              min={1}
                              max={200}
                              value={ruleInputs.under200}
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, under200: Number(e.target.value) }))
                              }
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-i500">Inc &lt;5 Cr (L)</label>
                            <input
                              id="r-i500"
                              type="number"
                              min={1}
                              max={200}
                              value={ruleInputs.under500}
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, under500: Number(e.target.value) }))
                              }
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-iover">Inc 5 Cr+ (L)</label>
                            <input
                              id="r-iover"
                              type="number"
                              min={1}
                              max={200}
                              value={ruleInputs.over500}
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, over500: Number(e.target.value) }))
                              }
                            />
                          </div>
                        </div>
                      )}
                    </div>
                  ) : (
                    <div className="data-note">
                      <strong>Official IPL 2027 pre-auction state</strong> — 181 retained/traded
                      players across all 10 teams &amp; 295 eligible pool players from{" "}
                      <code>iplt20.com/auction/2027</code>. Stats &amp; 2025/2026 form from
                      Cricsheet (ODC-By). Zero sold outcomes preloaded.
                    </div>
                  )}

                  <div className="entry-cta-row">
                    <button
                      type="button"
                      className="btn-primary"
                      onClick={() => void handleCreate()}
                      disabled={!authReady || busy}
                    >
                      Create room
                    </button>
                    <button
                      type="button"
                      onClick={() => void handleQuickPlay()}
                      disabled={!authReady || busy}
                    >
                      Quick Play
                    </button>
                  </div>
                </div>

                <form
                  className="entry-join"
                  onSubmit={(e) => {
                    e.preventDefault();
                    void handleJoinCode(codeInput, false);
                  }}
                  noValidate
                >
                  <label className="kicker" htmlFor="code-input">
                    Have a 6-digit invite code?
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
                    <button type="submit" disabled={!authReady || busy}>
                      Join
                    </button>
                  </div>
                  <button
                    type="button"
                    className="btn-ghost btn-sm"
                    style={{ alignSelf: "flex-start" }}
                    disabled={!authReady || busy}
                    onClick={() => void handleJoinCode(codeInput, true)}
                  >
                    Watch as spectator
                  </button>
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
                    className="btn-ghost btn-sm"
                    onClick={() => void refreshLobbies()}
                    disabled={!authReady}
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
                      <span className="lobby-row-name">{rm.roomName || `Room ${rm.code}`}</span>
                      <span className="lobby-row-mode">
                        {rm.mode === "replay_2027" ? "IPL 2027" : "Mega"}
                      </span>
                      <span className="lobby-row-host">
                        Host: {rm.hostName}
                        {rm.timerSec ? ` · ${rm.timerSec}s` : ""}
                      </span>
                      <span className="lobby-row-free num">
                        {rm.free} / {rm.total} free
                      </span>
                      <button
                        type="button"
                        onClick={() => void handleJoinCode(rm.code, false)}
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
                  <div className="kicker">IPL 2027 pool</div>
                  <div className="spec-val num">295 + 181 ret.</div>
                </div>
                <div className="spec-cell">
                  <div className="kicker">Mega real pool</div>
                  <div className="spec-val num">1,017 players</div>
                </div>
                <div className="spec-cell">
                  <div className="kicker">Money format</div>
                  <div className="spec-val is-price num">₹85 L / ₹12 Cr</div>
                </div>
                <div className="spec-cell">
                  <div className="kicker">Ranking weights</div>
                  <div className="spec-val num">20/20/20/25/10/5</div>
                </div>
              </div>
            </div>
            <p className="disclaimer" style={{ padding: "12px 16px" }}>
              Fan project — not affiliated with or endorsed by IPL/BCCI. Historical stats from
              Cricsheet (ODC-By).
            </p>
          </section>
        )}

        {state?.status === "waiting" && (
          <section className="lobby">
            <div className="lobby-head">
              <div>
                <div className="entry-opts">
                  <span className="kicker">{activeRules.label}</span>
                  <span className={`vis-tag ${state.isPrivate === false ? "is-public" : ""}`}>
                    {state.isPrivate === false ? "Public" : "Private"}
                  </span>
                </div>
                <h1 className="lobby-title">{state.roomName || `Room ${state.code}`}</h1>
                <div className="lobby-code-row">
                  <span className="room-code num">{state.code}</span>
                  <button
                    type="button"
                    className="btn-sm"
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
                    className="btn-sm"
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
                      className="btn-ghost btn-sm"
                      onClick={() =>
                        void setRoomVisibility(state.code, !(state.isPrivate ?? true)).then((res) => {
                          if (res.error) showError(res.error);
                          return refreshState(state.code);
                        })
                      }
                    >
                      {state.isPrivate === false ? "Make private" : "Make public"}
                    </button>
                  )}
                </div>
              </div>
              <div style={{ textAlign: "right" }}>
                <div className="kicker">
                  {Math.round(activeRules.timer / 1000)}s lot · +{Math.round(activeRules.extend / 1000)}s ext
                </div>
                <div style={{ fontFamily: "var(--display)", fontSize: 30, fontWeight: 800 }} className="num">
                  {takenCount} / 10 Franchises
                </div>
              </div>
            </div>

            <div className="lobby-layout">
              <div>
                <div className="tile-grid">
                  {state.teams.map((t) => {
                    const c = teamColor(t.id);
                    const isTakenOther = t.taken && !t.isMine;
                    return (
                      <button
                        key={t.id}
                        type="button"
                        className={`tile ${t.isMine ? "is-mine" : isTakenOther ? "is-taken" : ""}`}
                        style={{ borderTopColor: c.bg }}
                        onClick={() =>
                          void pickTeam(state.code, t.id).then((res) => {
                            if (res.error) showError(res.error);
                            return refreshState(state.code);
                          })
                        }
                        disabled={busy || isSpectator || isTakenOther}
                        aria-pressed={t.isMine}
                      >
                        <div className="tile-top">
                          <TeamBadge id={t.id} size="lg" />
                          {t.isReady ? (
                            <span className="tag-ready">Ready</span>
                          ) : t.isMine ? (
                            <span className="tag-lead">You</span>
                          ) : isTakenOther ? (
                            <span className="kicker">Taken</span>
                          ) : (
                            <span className="kicker">Open</span>
                          )}
                        </div>
                        <div style={{ width: "100%" }}>
                          {t.ownerName && (
                            <div className="tile-owner">
                              {t.ownerName}
                              {t.ownerId === state.hostId ? " (Host)" : ""}
                            </div>
                          )}
                          <div className="tile-purse num">{formatMoney(t.purse)}</div>
                          <div className="tile-sub num">
                            {t.squad.length} / {activeRules.maxSquad} players
                          </div>
                        </div>
                      </button>
                    );
                  })}
                </div>

                <div className="lobby-actions">
                  <div className="entry-opts">
                    {!isSpectator && mineTeam && (
                      <button
                        type="button"
                        className={state.myReady ? "btn-ghost" : "btn-primary"}
                        onClick={() =>
                          void setReady(state.code, !state.myReady).then((res) => {
                            if (res.error) showError(res.error);
                            return refreshState(state.code);
                          })
                        }
                        disabled={busy}
                      >
                        {state.myReady ? "Cancel ready" : "Ready up"}
                      </button>
                    )}
                    <button type="button" className="btn-ghost" onClick={() => void handleLeave()}>
                      Exit room
                    </button>
                  </div>
                  {state.isHost ? (
                    <div className="entry-opts">
                      <span className="kicker">
                        {takenCount < 2
                          ? "Need 2+ franchises"
                          : !allSeatedReady
                            ? "Waiting for all players ready"
                            : "All ready!"}
                      </span>
                      <button
                        type="button"
                        className="btn-primary"
                        onClick={() =>
                          void startAuction(state.code).then((res) => {
                            if (res.error) showError(res.error);
                            return refreshState(state.code);
                          })
                        }
                        disabled={busy || !allSeatedReady}
                      >
                        Start auction
                      </button>
                    </div>
                  ) : (
                    <span className="kicker">
                      {isSpectator
                        ? "Spectating (watch only)"
                        : "Waiting for host to start once everyone is ready"}
                    </span>
                  )}
                </div>

                <div className="members-strip">
                  <div className="kicker">Seated members ({state.members?.length ?? 0})</div>
                  <ul className="member-list">
                    {(state.members ?? []).map((m) => (
                      <li key={m.userId} className="member-row">
                        <div className="entry-opts">
                          <strong>{m.displayName}</strong>
                          {m.isHost && <span className="tag-host">Host</span>}
                          {m.teamId && <TeamBadge id={m.teamId} size="sm" />}
                          {m.isReady && <span className="tag-ready">Ready</span>}
                        </div>
                        {state.isHost && m.userId !== userId && (
                          <div className="entry-opts">
                            <button
                              type="button"
                              className="btn-ghost btn-sm"
                              onClick={() =>
                                void transferHost(state.code, m.userId).then((res) => {
                                  if (res.error) showError(res.error);
                                  return refreshState(state.code);
                                })
                              }
                            >
                              Make host
                            </button>
                            <button
                              type="button"
                              className="btn-danger btn-sm"
                              onClick={() => void handleKick(m.userId, m.displayName)}
                            >
                              Kick
                            </button>
                          </div>
                        )}
                      </li>
                    ))}
                  </ul>
                  {(state.spectators?.length ?? 0) > 0 && (
                    <>
                      <div className="kicker" style={{ marginTop: 12 }}>
                        Spectators ({state.spectators?.length ?? 0})
                      </div>
                      <ul className="member-list">
                        {(state.spectators ?? []).map((sp) => (
                          <li key={sp.userId} className="member-row">
                            <span>{sp.displayName}</span>
                            {state.isHost && (
                              <button
                                type="button"
                                className="btn-danger btn-sm"
                                onClick={() => void handleKick(sp.userId, sp.displayName)}
                              >
                                Kick
                              </button>
                            )}
                          </li>
                        ))}
                      </ul>
                    </>
                  )}
                </div>
              </div>

              <div className="rules-box" style={{ padding: 0, marginTop: 0 }}>
                <div className="col-head">
                  <h2>Lobby Chat</h2>
                  <span className="kicker">Last 100</span>
                </div>
                <ChatPanel
                  messages={messages}
                  onSend={handleSendChat}
                  onReact={handleReact}
                  myUserId={userId}
                  showReactions={false}
                />
              </div>
            </div>
          </section>
        )}

        {state?.status === "live" && (
          <section>
            <div className="ticker">
              <span className={`live-pill ${state.isPaused ? "is-paused" : ""}`}>
                {state.isPaused ? "Paused" : "Live"}
              </span>
              <span className="ticker-lot num">
                Lot {state.lot + 1} / {state.total}
              </span>
              {state.currentSet && (
                <>
                  <span className="ticker-sep" aria-hidden="true" />
                  <span className="ticker-set">{state.currentSet.name}</span>
                </>
              )}
              <span className="ticker-sep" aria-hidden="true" />
              <span className={`ticker-last ${state.last?.startsWith("SOLD:") ? "is-sold" : ""}`}>
                {state.last || state.roomName || "Opening lot"}
              </span>
            </div>

            <div className="mobile-tabs" role="tablist" aria-label="Auction panels">
              <button
                type="button"
                className="tab-btn"
                role="tab"
                aria-selected={mobileTab === "auction"}
                onClick={() => setMobileTab("auction")}
              >
                Auction
              </button>
              <button
                type="button"
                className="tab-btn"
                role="tab"
                aria-selected={mobileTab === "teams"}
                onClick={() => setMobileTab("teams")}
              >
                Teams
              </button>
              <button
                type="button"
                className="tab-btn"
                role="tab"
                aria-selected={mobileTab === "squad"}
                onClick={() => setMobileTab("squad")}
              >
                Squad{mineTeam ? ` (${mineTeam.squad.length})` : ""}
              </button>
              <button
                type="button"
                className="tab-btn"
                role="tab"
                aria-selected={mobileTab === "chat"}
                onClick={() => {
                  setMobileTab("chat");
                  setUnreadChat(0);
                }}
              >
                Chat{unreadChat > 0 && <span className="unread-dot">{unreadChat}</span>}
              </button>
            </div>

            <div className="arena" data-tab={mobileTab}>
              <aside className="col col-teams" aria-label="Franchise purses">
                <div className="col-head">
                  <h2>Teams</h2>
                  <span className="kicker">{takenCount} active</span>
                </div>
                <ul className="team-list">
                  {state.teams.map((t) => {
                    const c = teamColor(t.id);
                    const isLead = t.id === state.leader;
                    const isOut = optedOutSet.has(t.id);
                    const osCount = t.squad.filter((x) => x.overseas).length;
                    return (
                      <li
                        key={t.id}
                        className={`team-row ${isLead ? "is-leader" : ""} ${t.isMine ? "is-mine" : ""} ${isOut ? "is-out" : ""}`}
                        style={{ borderLeftColor: c.bg }}
                      >
                        <div className="team-row-left">
                          <TeamBadge id={t.id} size="sm" />
                          <div className="team-row-meta">
                            <div className="team-row-tags">
                              {isLead && <span className="tag-lead">Lead</span>}
                              {isOut && <span className="tag-out">Out</span>}
                              {t.ownerId === state.hostId && <span className="tag-host">Host</span>}
                              {t.ownerName && <span>{t.ownerName}</span>}
                              {!t.taken && <span>Unclaimed</span>}
                            </div>
                            <div className="team-row-counts num">
                              {t.squad.length}/{activeRules.maxSquad} · {osCount} OS
                            </div>
                          </div>
                        </div>
                        <div className="team-row-right">
                          <div className="team-row-purse num">{formatMoney(t.purse)}</div>
                          {state.isHost && t.taken && t.ownerId && t.ownerId !== userId && (
                            <button
                              type="button"
                              className="btn-danger btn-sm team-kick-btn"
                              onClick={() => void handleKick(t.ownerId!, t.ownerName || t.id)}
                              aria-label={`Kick ${t.ownerName || t.id}`}
                            >
                              Kick
                            </button>
                          )}
                        </div>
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

                <div className="float-reactions" aria-hidden="true">
                  {floatingReactions.map((r) => (
                    <span key={r.id} className="float-emoji">
                      {r.symbol}
                    </span>
                  ))}
                </div>

                <div className="stage-player">
                  {state.player && (
                    <>
                      <div className="player-top-meta">
                        <span className="role-tag">{state.player.role}</span>
                        <span className="player-flag">
                          {state.player.nationality || (state.player.overseas ? "Overseas" : "Indian")}
                        </span>
                        {state.player.age && (
                          <span className="player-flag num">Age {state.player.age}</span>
                        )}
                        {isPlayerStarred && <span className="tag-star">Shortlisted</span>}
                      </div>
                      <div className="player-name-row">
                        <h1 className={`player-name ${isPlayerStarred ? "is-starred" : ""}`}>
                          {state.player.name}
                        </h1>
                        <button
                          type="button"
                          className={`btn-sm ${isPlayerStarred ? "btn-primary" : "btn-ghost"}`}
                          onClick={() => toggleShortlist(state.player!.id)}
                          aria-pressed={isPlayerStarred}
                        >
                          {isPlayerStarred ? "Starred" : "Star"}
                        </button>
                      </div>
                      <div className="player-specs">
                        <div className="player-spec">
                          <span className="kicker">Base price</span>
                          <span className="player-spec-val is-price num">
                            {formatMoney(state.player.base)}
                          </span>
                        </div>
                        <div className="player-spec">
                          <span className="kicker">Role rating</span>
                          <span className="player-spec-val num">
                            {state.player.rating === null
                              ? "No stats"
                              : `${state.player.rating}${typeof state.player.confidence === "number" ? ` (${Math.round(state.player.confidence * 100)}%)` : ""}`}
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
                      {state.player.stats && (
                        <div className="stats-line num">
                          {state.player.stats.matches ?? 0} IPL matches
                          {typeof state.player.stats.runs === "number"
                            ? ` · ${state.player.stats.runs} runs (SR ${state.player.stats.strikeRate ?? "-"})`
                            : ""}
                          {typeof state.player.stats.wickets === "number" &&
                          state.player.stats.wickets > 0
                            ? ` · ${state.player.stats.wickets} wkts (Eco ${state.player.stats.economy ?? "-"})`
                            : ""}
                        </div>
                      )}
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
                      {formatMoney(currentPrice)}
                    </div>
                    <div className="leader-strip">
                      {state.leader ? (
                        <>
                          <TeamBadge id={state.leader} />
                          <span className="leader-value is-active">
                            {state.leader} leads
                            {state.teams.find((t) => t.id === state.leader)?.ownerName
                              ? ` · ${state.teams.find((t) => t.id === state.leader)?.ownerName}`
                              : ""}
                          </span>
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
                      <div className="clock-unit">{state.isPaused ? "paused" : "sec"}</div>
                    </div>
                  </div>
                </div>

                <div className="stage-actions">
                  <div className="bid-btn-row">
                    <button
                      type="button"
                      className="btn-primary bid-btn-desktop"
                      onClick={() => void handleBid()}
                      disabled={!canBid}
                    >
                      {isSpectator
                        ? "Spectating (watch only)"
                        : !mineTeam
                          ? "No franchise selected"
                          : state.isPaused
                            ? "Auction paused"
                            : isMyTeamOptedOut
                              ? "Opted out for this lot"
                              : isLeaderMine
                                ? "You hold the highest bid"
                                : timerExpired
                                  ? "Closing lot..."
                                  : `Bid ${formatMoney(state.next)}`}
                    </button>
                    <button
                      type="button"
                      className="pass-btn"
                      onClick={() => void handlePass()}
                      disabled={
                        busy ||
                        isSpectator ||
                        !mineTeam ||
                        state.isPaused ||
                        isLeaderMine ||
                        isMyTeamOptedOut
                      }
                    >
                      {isMyTeamOptedOut ? "Opted out" : "Not interested"}
                    </button>
                  </div>

                  <div className="stage-action-meta">
                    <span className="num">
                      {squadNeeds
                        ? `Purse: ${formatMoney(mineTeam!.purse)} · Max safe bid: ${formatMoney(squadNeeds.maxAffordableBid)}`
                        : "Spectating"}
                    </span>
                    {state.isHost && (
                      <div className="entry-opts">
                        <button
                          type="button"
                          className="btn-ghost btn-sm"
                          onClick={() =>
                            void (state.isPaused
                              ? resumeAuction(state.code)
                              : pauseAuction(state.code)
                            ).then((res) => {
                              if (res.error) showError(res.error);
                              return refreshState(state.code);
                            })
                          }
                        >
                          {state.isPaused ? "Resume" : "Pause"}
                        </button>
                        <button
                          type="button"
                          className="btn-ghost btn-sm"
                          onClick={() =>
                            void skipLot(state.code).then((res) => {
                              if (res.error) showError(res.error);
                              return refreshState(state.code);
                            })
                          }
                        >
                          Skip lot
                        </button>
                        <button
                          type="button"
                          className="btn-danger btn-sm"
                          onClick={() => {
                            if (!confirmEnd) {
                              setConfirmEnd(true);
                              if (confirmTimerRef.current)
                                window.clearTimeout(confirmTimerRef.current);
                              confirmTimerRef.current = window.setTimeout(
                                () => setConfirmEnd(false),
                                3500
                              );
                            } else {
                              setConfirmEnd(false);
                              void endAuction(state.code).then((res) => {
                                if (res.error) showError(res.error);
                                return refreshState(state.code);
                              });
                            }
                          }}
                        >
                          {confirmEnd ? "Confirm end" : "End auction"}
                        </button>
                      </div>
                    )}
                  </div>

                  {(state.lotBids?.length ?? 0) > 0 && (
                    <div className="lot-bids">
                      <span className="kicker">Current lot bid history</span>
                      <div className="lot-bids-list">
                        {(state.lotBids ?? []).slice(0, 6).map((b) => (
                          <span key={b.id} className="lot-bid-chip num">
                            {b.teamId}: {formatMoney(b.amount)}
                          </span>
                        ))}
                      </div>
                    </div>
                  )}
                </div>
              </div>

              <aside className="col col-right" data-rtab={rightTab} aria-label="Squad, chat, and sets">
                <div className="right-tabs" role="tablist" aria-label="Right panel tabs">
                  <button
                    type="button"
                    className="tab-btn"
                    role="tab"
                    aria-selected={rightTab === "squad"}
                    onClick={() => setRightTab("squad")}
                  >
                    Squad
                  </button>
                  <button
                    type="button"
                    className="tab-btn"
                    role="tab"
                    aria-selected={rightTab === "chat"}
                    onClick={() => {
                      setRightTab("chat");
                      setUnreadChat(0);
                    }}
                  >
                    Chat{unreadChat > 0 && <span className="unread-dot">{unreadChat}</span>}
                  </button>
                  <button
                    type="button"
                    className="tab-btn"
                    role="tab"
                    aria-selected={rightTab === "sets"}
                    onClick={() => setRightTab("sets")}
                  >
                    Sets/Log
                  </button>
                </div>

                <div className="rpanel rpanel-chat">
                  <ChatPanel
                    messages={messages}
                    onSend={handleSendChat}
                    onReact={handleReact}
                    myUserId={userId}
                  />
                </div>

                <div className="rpanel rpanel-sets">
                  <div className="sets-panel">
                    <div className="lobbies-head" style={{ paddingBottom: 6 }}>
                      <span className="kicker">Upcoming sets</span>
                      <select
                        aria-label="Filter sets by role"
                        value={setFilter}
                        onChange={(e) => setSetFilter(e.target.value)}
                        style={{ minHeight: 36, fontSize: 12 }}
                      >
                        <option value="ALL">All</option>
                        <option value="BAT">BAT</option>
                        <option value="WK">WK</option>
                        <option value="AR">AR</option>
                        <option value="BOWL">BOWL</option>
                      </select>
                    </div>
                    <div style={{ maxHeight: 210, overflowY: "auto" }}>
                      {upcomingSets.slice(0, 12).map((s) => (
                        <div
                          key={s.name}
                          className={`set-chip ${state.currentSet?.name === s.name ? "is-current" : ""}`}
                        >
                          <span>{s.name}</span>
                          <span className="num">{s.count} players</span>
                        </div>
                      ))}
                    </div>

                    <div className="lobbies-head" style={{ paddingTop: 10, paddingBottom: 6 }}>
                      <span className="kicker">Sales log</span>
                      <select
                        aria-label="Filter sales log by team"
                        value={salesFilter}
                        onChange={(e) => setSalesFilter(e.target.value)}
                        style={{ minHeight: 36, fontSize: 12 }}
                      >
                        <option value="ALL">All</option>
                        {state.teams.map((t) => (
                          <option key={t.id} value={t.id}>
                            {t.id}
                          </option>
                        ))}
                      </select>
                    </div>
                    <div style={{ maxHeight: 220, overflowY: "auto" }}>
                      {filteredSales.length === 0 ? (
                        <p className="empty-note" style={{ padding: "8px 0" }}>
                          No sales recorded yet.
                        </p>
                      ) : (
                        filteredSales.map((sl) => (
                          <div key={sl.playerId} className="set-chip">
                            <span>
                              {sl.playerName} ({sl.teamId})
                            </span>
                            <span className="num" style={{ color: "var(--gold)", fontWeight: 800 }}>
                              {formatMoney(sl.price)}
                            </span>
                          </div>
                        ))
                      )}
                    </div>
                  </div>
                </div>

                <div className="rpanel rpanel-squad">
                  {!mineTeam || !squadNeeds ? (
                    <p className="empty-note">Spectating or no franchise picked.</p>
                  ) : (
                    <>
                      <div className="squad-summary">
                        <div className="squad-team-head">
                          <div>
                            <div className="kicker">Remaining purse</div>
                            <div className="squad-purse num">{formatMoney(mineTeam.purse)}</div>
                          </div>
                          <TeamBadge id={mineTeam.id} size="sm" />
                        </div>
                        <div>
                          <div className="kicker num">
                            Max safe bid: {formatMoney(squadNeeds.maxAffordableBid)}
                          </div>
                          <div className="safety-meter" aria-hidden="true">
                            <div
                              className="safety-fill"
                              style={{ width: `${squadNeeds.safetyPct.toFixed(1)}%` }}
                            />
                          </div>
                        </div>
                        <div className="squad-stats-row">
                          <div className="squad-stat">
                            <div className="kicker">Squad</div>
                            <div className="squad-stat-val num">
                              {squadNeeds.total} / {squadNeeds.maxSquad}
                            </div>
                          </div>
                          <div className="squad-stat">
                            <div className="kicker">OS left</div>
                            <div className="squad-stat-val num">{squadNeeds.overseasLeft}</div>
                          </div>
                        </div>
                        <div className="role-counts">
                          {(["BAT", "BOWL", "AR", "WK"] as const).map((r) => (
                            <div key={r} className="role-count-cell">
                              <strong className="num">{squadNeeds.roleCounts[r]}</strong>
                              {r}
                            </div>
                          ))}
                        </div>
                        {squadNeeds.warnings.length > 0 && (
                          <ul className="needs-list">
                            {squadNeeds.warnings.slice(0, 3).map((w) => (
                              <li key={w} className="needs-item">
                                {w}
                              </li>
                            ))}
                          </ul>
                        )}
                      </div>
                      <ul className="squad-list">
                        {mineTeam.squad.map((x) => (
                          <li key={x.id} className="squad-item">
                            <div>
                              <div className="squad-item-name">{x.name}</div>
                              <div className="squad-item-meta">
                                {x.role} · {x.overseas ? "OS" : "IND"}
                                {x.isRetained ? " · Retained" : ""}
                              </div>
                            </div>
                            <div className="squad-item-price num">{formatMoney(x.price)}</div>
                          </li>
                        ))}
                      </ul>
                    </>
                  )}
                </div>
              </aside>
            </div>
          </section>
        )}

        {state?.status === "done" && (
          <ResultsView
            code={state.code}
            roomName={state.roomName || `Room ${state.code}`}
            modeLabel={activeRules.label}
            rules={activeRules}
            results={state.results || []}
            unclaimedResults={state.unclaimedResults || []}
            awards={state.awards || []}
            teams={state.teams}
            salesLog={state.salesLog || []}
            mineTeamId={state.mine}
            isHost={state.isHost}
            rematchCode={state.rematchCode}
            onRematch={() => void handleRematch()}
            onJoinRematch={(c) => void handleJoinCode(c, false)}
            onNewRoom={() => void handleLeave()}
            onHome={() => void handleLeave()}
            busy={busy}
          />
        )}
      </main>

      {state?.status === "live" && mineTeam && !isSpectator && (
        <div className="dock">
          <div className="dock-info">
            <div className="dock-price num">{formatMoney(currentPrice)}</div>
            <div className="dock-sub num" ref={dockSubRef}>
              --
            </div>
          </div>
          <button
            type="button"
            className="dock-pass"
            onClick={() => void handlePass()}
            disabled={busy || state.isPaused || isLeaderMine || isMyTeamOptedOut}
          >
            {isMyTeamOptedOut ? "Out" : "Pass"}
          </button>
          <button
            type="button"
            className="btn-primary dock-btn"
            onClick={() => void handleBid()}
            disabled={!canBid}
          >
            {state.isPaused
              ? "Paused"
              : isMyTeamOptedOut
                ? "Opted out"
                : isLeaderMine
                  ? "Leading"
                  : timerExpired
                    ? "Closing..."
                    : `Bid ${formatMoney(state.next)}`}
          </button>
        </div>
      )}
    </>
  );
}

export default function AuctionArenaPage() {
  return (
    <ErrorBoundary>
      <AuctionArenaInner />
    </ErrorBoundary>
  );
}
