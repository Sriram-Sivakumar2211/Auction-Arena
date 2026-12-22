"use client";

import React, { startTransition, useCallback, useEffect, useMemo, useRef, useState } from "react";
import dynamic from "next/dynamic";
import type { RealtimeChannel } from "@supabase/supabase-js";
import { getSupabaseBrowserClient } from "@/lib/supabase";
import {
  createRoom,
  endAuction,
  ensureSignedIn,
  finalizeLot,
  getChatMessages,
  getProfile,
  getRoomDynamicState,
  getRoomState,
  getRoomStaticState,
  getTeamSquad,
  joinRoom,
  kickMember,
  leaveRoom,
  listPublicRooms,
  markNotInterested,
  newRequestId,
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
  startAcceleratedRound,
  startAuction,
  transferHost,
} from "@/lib/auction-api";
import {
  formatMoney,
  validateDisplayName,
  validateRoomName,
  type RulePresetKey,
} from "@/lib/format";
import {
  loadSoundSettings,
  playBidSound,
  playSoldSound,
  playUnsoldSound,
  saveSoundSettings,
  unlockAudio,
  vibrateLight,
  type SoundSettings,
} from "@/lib/sound";
import { computeSquadNeeds } from "@/lib/analytics";
import { ErrorBoundary } from "@/components/ErrorBoundary";
import { HeaderBar } from "@/components/HeaderBar";
import { FranchiseList } from "@/components/FranchiseList";
import { BidStage } from "@/components/BidStage";
import { SquadPanel } from "@/components/SquadPanel";
import { ChatPanel } from "@/components/ChatPanel";
import { SetsLogPanel } from "@/components/SetsLogPanel";
import type {
  AuctionMode,
  ChatMessage,
  LotClosedEvent,
  LotPatchEvent,
  MegaRulesInput,
  PublicRoomSummary,
  RoomDynamicState,
  RoomRulesView,
  RoomStaticState,
  SquadPlayerView,
  TeamView,
} from "@/lib/types";

const HomeView = dynamic(() => import("@/components/HomeView").then((m) => m.HomeView));
const LobbyView = dynamic(() => import("@/components/LobbyView").then((m) => m.LobbyView));
const ResultsView = dynamic(() => import("@/components/ResultsView").then((m) => m.ResultsView), {
  ssr: false,
});
const TeamSquadModal = dynamic(
  () => import("@/components/TeamSquadModal").then((m) => m.TeamSquadModal),
  { ssr: false }
);
const PlayerSearchDrawer = dynamic(
  () => import("@/components/PlayerSearchDrawer").then((m) => m.PlayerSearchDrawer),
  { ssr: false }
);

const NAME_STORAGE_KEY = "aa_display_name";
const SHORTLIST_KEY_PREFIX = "aa_shortlist_";

type MobileTab = "auction" | "teams" | "squad" | "chat";
type RightTab = "squad" | "chat" | "sets";

const DEFAULT_RULES: RoomRulesView = {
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

function AuctionArenaInner() {
  // Identity & auth
  const [authReady, setAuthReady] = useState(false);
  const [userId, setUserId] = useState<string | null>(null);
  const [displayName, setDisplayName] = useState<string | null>(null);
  const [nameDraft, setNameDraft] = useState("");
  const [nameErr, setNameErr] = useState("");
  const [editingName, setEditingName] = useState(false);

  // Home & room data (split static + dynamic + lazy mySquad)
  const [roomCheckDone, setRoomCheckDone] = useState(false);
  const [publicRooms, setPublicRooms] = useState<PublicRoomSummary[]>([]);
  const [codeInput, setCodeInput] = useState("");
  const [activeCode, setActiveCode] = useState<string | null>(null);
  const [loadingRoom, setLoadingRoom] = useState(false);
  const [staticState, setStaticState] = useState<RoomStaticState | null>(null);
  const [dynState, setDynState] = useState<RoomDynamicState | null>(null);
  const [mySquad, setMySquad] = useState<SquadPlayerView[]>([]);
  const [loadingSquad, setLoadingSquad] = useState(false);
  const [fullResultsTeams, setFullResultsTeams] = useState<TeamView[] | null>(null);
  const [messages, setMessages] = useState<ChatMessage[]>([]);
  const [unreadChat, setUnreadChat] = useState(0);
  const [floatingReactions, setFloatingReactions] = useState<{ id: number; symbol: string }[]>([]);
  const [kickedMsg, setKickedMsg] = useState("");

  // Optimistic bid & lightweight action state
  const [pendingBid, setPendingBid] = useState<{ amount: number; requestId: string } | null>(null);
  const [actionBusy, setActionBusy] = useState(false);
  const [timerExpired, setTimerExpired] = useState(false);
  const [msg, setMsg] = useState("");
  const [msgKind, setMsgKind] = useState<"info" | "error">("info");
  const [connected, setConnected] = useState(false);
  const [isOffline, setIsOffline] = useState(false);
  const [connLabel, setConnLabel] = useState("Connecting");
  const [onlineCount, setOnlineCount] = useState(0);
  const [mobileTab, setMobileTab] = useState<MobileTab>("auction");
  const [rightTab, setRightTab] = useState<RightTab>("squad");
  const [stampText, setStampText] = useState("");
  const [liveAnnounce, setLiveAnnounce] = useState("");
  const [shortlist, setShortlist] = useState<number[]>([]);
  const [inspectTeam, setInspectTeam] = useState<TeamView | null>(null);
  const [showPoolSearch, setShowPoolSearch] = useState(false);
  const [reconnectNonce, setReconnectNonce] = useState(0);
  const [sound, setSound] = useState<SoundSettings>({ muted: false, volume: 0.35 });

  // Refs for hot paths, clock drift smoothing, Realtime coalescing, and non-bid retry queue
  const channelRef = useRef<RealtimeChannel | null>(null);
  const clockOffsetRef = useRef(0);
  const finalizeGuardRef = useRef<string | null>(null);
  const finalizeRetryTimerRef = useRef<number | null>(null);
  const refreshDebounceRef = useRef<number | null>(null);
  const patchRafRef = useRef<number | null>(null);
  const pendingLotPatchRef = useRef<LotPatchEvent | null>(null);
  const pendingBidInFlightRef = useRef(false);
  const localBidSeqRef = useRef(0);
  const prevLotRef = useRef<number | null>(null);
  const prevBidRef = useRef<number | null>(null);
  const prevLastRef = useRef<string | null>(null);
  const hasSnapshotRef = useRef(false);
  const wasDisconnectedRef = useRef(false);
  const loadedSquadTeamRef = useRef<string | null>(null);
  const reactionIdRef = useRef(0);
  const stampTimerRef = useRef<number | null>(null);
  const msgTimerRef = useRef<number | null>(null);
  const soundRef = useRef<SoundSettings>(sound);
  const mobileTabRef = useRef<MobileTab>(mobileTab);
  const rightTabRef = useRef<RightTab>(rightTab);
  const mineRef = useRef<string | null>(null);
  const dockSubRef = useRef<HTMLDivElement | null>(null);
  const offlineQueueRef = useRef<Array<() => Promise<unknown>>>([]);

  useEffect(() => { soundRef.current = sound; }, [sound]);
  useEffect(() => { mobileTabRef.current = mobileTab; }, [mobileTab]);
  useEffect(() => { rightTabRef.current = rightTab; }, [rightTab]);
  useEffect(() => { mineRef.current = dynState?.mine ?? null; }, [dynState?.mine]);

  // Smoothly correct clock offset without jumps
  const syncServerClock = useCallback((serverNow?: string) => {
    if (!serverNow) return;
    const serverMs = new Date(serverNow).getTime();
    if (Number.isNaN(serverMs)) return;
    const rawOffset = serverMs - Date.now();
    if (clockOffsetRef.current === 0 || Math.abs(rawOffset - clockOffsetRef.current) > 1500) {
      clockOffsetRef.current = rawOffset;
    } else {
      clockOffsetRef.current = Math.round(clockOffsetRef.current * 0.7 + rawOffset * 0.3);
    }
  }, []);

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
      }, 2800);
    }
  }, []);

  useEffect(() => {
    setSound(loadSoundSettings());
    setIsOffline(typeof navigator !== "undefined" ? !navigator.onLine : false);
    const onOffline = () => setIsOffline(true);
    const onOnline = () => {
      setIsOffline(false);
      const q = offlineQueueRef.current.splice(0);
      for (const fn of q) void fn();
    };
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

  const toggleShortlist = useCallback(
    (playerId: number) => {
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
    },
    [activeCode]
  );

  const updateSound = useCallback((patch: Partial<SoundSettings>) => {
    unlockAudio();
    setSound((prev) => {
      const next = { ...prev, ...patch };
      saveSoundSettings(next);
      return next;
    });
  }, []);

  const refreshLobbies = useCallback(async () => {
    try {
      const list = await listPublicRooms();
      startTransition(() => setPublicRooms(list));
    } catch {
      // ignore offline
    }
  }, []);

  const appendOrReplaceChat = useCallback((incoming: ChatMessage, replaced = false) => {
    startTransition(() => {
      setMessages((prev) => {
        if (replaced) {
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
    });
  }, []);

  // Apply authoritative dynamic state (from initial load, gap resync, or reconnect)
  const applyDynamicSnapshot = useCallback(
    (snapshot: RoomDynamicState, code: string) => {
      syncServerClock(snapshot.serverNow);
      const seq = snapshot.bidSeq ?? 0;
      if (seq > localBidSeqRef.current) localBidSeqRef.current = seq;

      if (
        hasSnapshotRef.current &&
        snapshot.status === "live" &&
        snapshot.lot === prevLotRef.current &&
        snapshot.bid > (prevBidRef.current ?? 0)
      ) {
        playBidSound(soundRef.current);
        setLiveAnnounce(
          `${snapshot.leader || "Bid"} at ${formatMoney(snapshot.bid)} for ${snapshot.player?.name || "player"}`
        );
      }

      if (hasSnapshotRef.current && snapshot.last && snapshot.last !== prevLastRef.current) {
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
        setTimerExpired(false);
        finalizeGuardRef.current = null;
      }

      prevLotRef.current = snapshot.lot;
      prevBidRef.current = snapshot.bid;
      prevLastRef.current = snapshot.last;
      hasSnapshotRef.current = true;
      mineRef.current = snapshot.mine;
      setDynState(snapshot);
      setLoadingRoom(false);

      if (snapshot.mySquad && snapshot.mySquad.length > 0) {
        startTransition(() => setMySquad(snapshot.mySquad!));
        if (snapshot.mine) loadedSquadTeamRef.current = `${code}:${snapshot.mine}`;
      }

      if (snapshot.status === "done") {
        void getRoomState(code)
          .then((full) => startTransition(() => setFullResultsTeams(full.teams)))
          .catch(() => {});
      }
    },
    [syncServerClock]
  );

  const refreshDynamic = useCallback(
    async (roomCode: string) => {
      try {
        const snapshot = await getRoomDynamicState(roomCode, false);
        applyDynamicSnapshot(snapshot, roomCode);
      } catch (err) {
        setLoadingRoom(false);
        const e = err as Error & { kicked?: boolean };
        if (e?.kicked) {
          setKickedMsg(e.message);
          window.sessionStorage.removeItem("aa_room");
          setActiveCode(null);
          setDynState(null);
          setStaticState(null);
          return;
        }
        showError(e?.message || "Failed to sync room state");
      }
    },
    [applyDynamicSnapshot, showError]
  );

  const scheduleRefresh = useCallback(
    (roomCode: string) => {
      if (refreshDebounceRef.current) window.clearTimeout(refreshDebounceRef.current);
      refreshDebounceRef.current = window.setTimeout(() => {
        void refreshDynamic(roomCode);
      }, 65);
    },
    [refreshDynamic]
  );

  // Lazy load full squad only when Squad panel is opened or mineTeam changes
  useEffect(() => {
    if (!activeCode || !dynState || dynState.status !== "live" || !dynState.mine) return;
    const key = `${activeCode}:${dynState.mine}`;
    const squadOpen = rightTab === "squad" || mobileTab === "squad";
    if (!squadOpen || loadedSquadTeamRef.current === key) return;

    let cancelled = false;
    setLoadingSquad(true);
    void getTeamSquad(activeCode, dynState.mine, 0, 100)
      .then((res) => {
        if (cancelled) return;
        startTransition(() => setMySquad(res.squad));
        loadedSquadTeamRef.current = key;
      })
      .catch(() => {})
      .finally(() => {
        if (!cancelled) setLoadingSquad(false);
      });
    return () => {
      cancelled = true;
    };
  }, [activeCode, dynState?.status, dynState?.mine, rightTab, mobileTab]);

  useEffect(() => {
    const showDock = dynState?.status === "live" && !!dynState.mine && dynState.myRole !== "spectator";
    document.body.classList.toggle("has-dock", showDock);
    return () => {
      document.body.classList.remove("has-dock");
    };
  }, [dynState?.status, dynState?.mine, dynState?.myRole]);

  // Initial auth + restore cached name immediately (avoid profile waterfall!)
  useEffect(() => {
    let mounted = true;
    const cachedName = window.localStorage.getItem(NAME_STORAGE_KEY);
    if (cachedName && !validateDisplayName(cachedName)) {
      const clean = cachedName.trim();
      setDisplayName(clean);
      setNameDraft(clean);
    }
    const params = new URLSearchParams(window.location.search);
    const savedCode = params.get("room") || window.sessionStorage.getItem("aa_room");
    if (savedCode && /^\d{6}$/.test(savedCode)) {
      setCodeInput(savedCode);
      setActiveCode(savedCode);
      setLoadingRoom(true);
    }
    setRoomCheckDone(true);

    (async () => {
      try {
        const user = await ensureSignedIn();
        if (!mounted) return;
        setUserId(user.id);
        setAuthReady(true);
        setConnLabel("Ready");

        // Sync profile name in parallel without blocking room enter
        void getProfile()
          .then((prof) => {
            if (!mounted) return;
            if (prof.displayName) {
              setDisplayName(prof.displayName);
              setNameDraft(prof.displayName);
              window.localStorage.setItem(NAME_STORAGE_KEY, prof.displayName);
            } else if (cachedName && !validateDisplayName(cachedName)) {
              void setProfileName(cachedName.trim());
            }
          })
          .catch(() => {});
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

  // Public waiting rooms on Home
  useEffect(() => {
    if (!authReady || !displayName || activeCode) return;
    void refreshLobbies();
    const id = window.setInterval(() => void refreshLobbies(), 15000);
    return () => window.clearInterval(id);
  }, [authReady, displayName, activeCode, refreshLobbies]);

  // Flush coalesced lot_patch on next animation frame
  const flushCoalescedPatch = useCallback(
    (code: string) => {
      const patch = pendingLotPatchRef.current;
      pendingLotPatchRef.current = null;
      patchRafRef.current = null;
      if (!patch) return;

      syncServerClock(patch.serverNow);
      if (patch.bidSeq <= localBidSeqRef.current) return;
      if (patch.bidSeq > localBidSeqRef.current + 1) {
        localBidSeqRef.current = patch.bidSeq;
        scheduleRefresh(code);
        return;
      }
      localBidSeqRef.current = patch.bidSeq;

      setDynState((prev) => {
        if (!prev || prev.lot !== patch.lot) return prev;
        const nextLotBids = patch.bidEntry
          ? [patch.bidEntry, ...(prev.lotBids ?? []).filter((b) => b.id !== patch.bidEntry!.id)].slice(0, 10)
          : prev.lotBids;
        return {
          ...prev,
          bid: patch.bid,
          leader: patch.leader,
          leaderName: patch.leaderName ?? prev.leaderName,
          next: patch.next,
          bidSeq: patch.bidSeq,
          lotEndsAt: patch.lotEndsAt,
          serverNow: patch.serverNow,
          lotBids: nextLotBids,
        };
      });

      if (patch.bid > (prevBidRef.current ?? 0)) {
        prevBidRef.current = patch.bid;
        playBidSound(soundRef.current);
        setLiveAnnounce(`${patch.leader} at ${formatMoney(patch.bid)}`);
      }
      if (patch.chatPatch?.message) {
        appendOrReplaceChat(patch.chatPatch.message, patch.chatPatch.replaced);
      }
    },
    [appendOrReplaceChat, scheduleRefresh, syncServerClock]
  );

  // Single private Realtime channel + patch listeners + parallel initial load (zero duplicate calls)
  useEffect(() => {
    if (!activeCode || !userId || !authReady) return;

    const supabase = getSupabaseBrowserClient();
    let cancelled = false;
    wasDisconnectedRef.current = false;
    localBidSeqRef.current = 0;
    setConnLabel("Connecting");

    // Fetch static (cached once) + dynamic + chat strictly in parallel
    void Promise.all([
      getRoomStaticState(activeCode).then((st) => {
        if (!cancelled) setStaticState(st);
      }),
      getRoomDynamicState(activeCode, false).then((dyn) => {
        if (!cancelled) applyDynamicSnapshot(dyn, activeCode);
      }),
      getChatMessages(activeCode, 100)
        .then((list) => {
          if (!cancelled) setMessages(list);
        })
        .catch(() => {}),
    ]).catch((err) => {
      if (cancelled) return;
      setLoadingRoom(false);
      const e = err as Error & { kicked?: boolean };
      if (e?.kicked) {
        setKickedMsg(e.message);
        window.sessionStorage.removeItem("aa_room");
        setActiveCode(null);
        setDynState(null);
        setStaticState(null);
        return;
      }
      showError(e?.message || "Failed to load room");
    });

    void (async () => {
      try {
        await supabase.realtime.setAuth();
      } catch {
        // continue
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
        .on("broadcast", { event: "lot_patch" }, (evt) => {
          const patch = evt.payload as LotPatchEvent | undefined;
          if (!patch || typeof patch.bidSeq !== "number") return;
          if (
            !pendingLotPatchRef.current ||
            patch.bidSeq > pendingLotPatchRef.current.bidSeq
          ) {
            pendingLotPatchRef.current = patch;
          }
          if (patchRafRef.current === null) {
            patchRafRef.current = window.requestAnimationFrame(() =>
              flushCoalescedPatch(activeCode)
            );
          }
        })
        .on("broadcast", { event: "lot_closed" }, (evt) => {
          const closed = evt.payload as LotClosedEvent | undefined;
          if (!closed) return;
          syncServerClock(closed.serverNow);
          if (closed.bidSeq <= localBidSeqRef.current) return;
          if (closed.bidSeq > localBidSeqRef.current + 1) {
            localBidSeqRef.current = closed.bidSeq;
            scheduleRefresh(activeCode);
            return;
          }
          localBidSeqRef.current = closed.bidSeq;

          if (closed.last?.startsWith("SOLD:")) {
            setStampText(closed.last);
            playSoldSound(soundRef.current);
            setLiveAnnounce(closed.last);
            if (stampTimerRef.current) window.clearTimeout(stampTimerRef.current);
            stampTimerRef.current = window.setTimeout(() => setStampText(""), 2200);
          } else if (closed.last?.startsWith("UNSOLD:")) {
            playUnsoldSound(soundRef.current);
            setLiveAnnounce(closed.last);
          }

          setTimerExpired(false);
          finalizeGuardRef.current = null;
          prevLotRef.current = closed.lot;
          prevBidRef.current = closed.bid ?? 0;
          prevLastRef.current = closed.last;

          setDynState((prev) => {
            if (!prev) return prev;
            const nextTeams = closed.soldTeam
              ? prev.teams.map((t) =>
                  t.id === closed.soldTeam!.id
                    ? {
                        ...t,
                        purse: closed.soldTeam!.purse,
                        squadCount: closed.soldTeam!.squadCount,
                        overseasCount: closed.soldTeam!.overseasCount,
                      }
                    : t
                )
              : prev.teams;
            const nextSales =
              closed.saleEntry && !prev.salesLog?.some((s) => s.playerId === closed.saleEntry!.playerId)
                ? [closed.saleEntry, ...(prev.salesLog ?? [])].slice(0, 20)
                : prev.salesLog;

            return {
              ...prev,
              status: closed.status,
              isPaused: false,
              pausedRemainingMs: null,
              lot: closed.lot,
              roundNumber: closed.roundNumber ?? prev.roundNumber,
              unsoldCount: closed.unsoldCount ?? prev.unsoldCount,
              last: closed.last,
              bid: closed.bid ?? 0,
              leader: closed.leader ?? null,
              leaderName: null,
              next: closed.next ?? 0,
              bidSeq: closed.bidSeq,
              lotEndsAt: closed.lotEndsAt ?? null,
              serverNow: closed.serverNow,
              player: closed.player !== undefined ? closed.player : prev.player,
              currentSet: closed.currentSet !== undefined ? closed.currentSet : prev.currentSet,
              optedOutTeams: [],
              teams: nextTeams,
              lotBids: [],
              salesLog: nextSales,
            };
          });

          if (closed.saleEntry && closed.soldTeam) {
            const myTeamId = mineRef.current;
            if (myTeamId && myTeamId === closed.soldTeam.id) {
              startTransition(() => {
                setMySquad((prev) => {
                  if (prev.some((p) => p.id === closed.saleEntry!.playerId)) {
                    return prev;
                  }
                  return [
                    {
                      id: closed.saleEntry!.playerId,
                      name: closed.saleEntry!.playerName,
                      role: closed.saleEntry!.role,
                      overseas: closed.saleEntry!.overseas,
                      nationality: closed.saleEntry!.nationality,
                      base: closed.saleEntry!.base ?? closed.saleEntry!.price,
                      rating: closed.saleEntry!.rating ?? null,
                      price: closed.saleEntry!.price,
                      isRetained: false,
                    },
                    ...prev,
                  ];
                });
              });
            }
          }

          if (closed.chatMessages) {
            for (const cm of closed.chatMessages) {
              appendOrReplaceChat(cm, false);
            }
          }

          // When auction reaches 'done', pull final ranking & awards once
          if (closed.status === "done") {
            scheduleRefresh(activeCode);
          }
        })
        .on("broadcast", { event: "optout_patch" }, (evt) => {
          const op = evt.payload as { bidSeq?: number; optedOutTeams?: string[] } | undefined;
          if (!op?.optedOutTeams) return;
          if (typeof op.bidSeq === "number") {
            if (op.bidSeq <= localBidSeqRef.current) return;
            localBidSeqRef.current = op.bidSeq;
          }
          setDynState((prev) =>
            prev
              ? { ...prev, optedOutTeams: op.optedOutTeams, bidSeq: op.bidSeq ?? prev.bidSeq }
              : prev
          );
        })
        .on("broadcast", { event: "state_changed" }, (evt) => {
          const p = evt.payload as {
            bidSeq?: number;
            chatMessage?: ChatMessage;
            chatMessages?: ChatMessage[];
          } | undefined;
          if (p?.chatMessage) appendOrReplaceChat(p.chatMessage, false);
          if (p?.chatMessages) {
            for (const cm of p.chatMessages) appendOrReplaceChat(cm, false);
          }
          if (typeof p?.bidSeq === "number" && p.bidSeq <= localBidSeqRef.current) return;
          scheduleRefresh(activeCode);
        })
        .on("broadcast", { event: "chat_message" }, (evt) => {
          const payload = evt.payload as { replaced?: boolean; message?: ChatMessage } | undefined;
          if (payload?.message) appendOrReplaceChat(payload.message, Boolean(payload.replaced));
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
            // Only resync if recovering from a drop/reconnect (avoids duplicate initial fetch!)
            if (wasDisconnectedRef.current) {
              wasDisconnectedRef.current = false;
              scheduleRefresh(activeCode);
              void getChatMessages(activeCode, 100)
                .then((list) => setMessages(list))
                .catch(() => {});
            }
          } else if (status === "CHANNEL_ERROR" || status === "TIMED_OUT") {
            wasDisconnectedRef.current = true;
            setConnected(false);
            setConnLabel("Reconnecting");
            showError(
              err?.message
                ? `Realtime error: ${err.message}`
                : "Realtime connection interrupted. Reconnecting..."
            );
          } else if (status === "CLOSED") {
            wasDisconnectedRef.current = true;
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
      if (patchRafRef.current !== null) window.cancelAnimationFrame(patchRafRef.current);
      if (channelRef.current) {
        void supabase.removeChannel(channelRef.current);
        channelRef.current = null;
      }
    };
  }, [
    activeCode,
    userId,
    authReady,
    reconnectNonce,
    applyDynamicSnapshot,
    appendOrReplaceChat,
    flushCoalescedPatch,
    scheduleRefresh,
    showError,
    showInfo,
    syncServerClock,
  ]);

  // Free-tier optimization #1: release Realtime slot as soon as the auction finishes
  useEffect(() => {
    if (dynState?.status !== "done" || !channelRef.current) return;
    const supabase = getSupabaseBrowserClient();
    const ch = channelRef.current;
    channelRef.current = null;
    void supabase.removeChannel(ch);
    setConnected(false);
    setOnlineCount(0);
    setConnLabel("Finished");
  }, [dynState?.status]);

  // Free-tier optimization #3: pause idle hidden waiting-room tabs after 10 min, resync on return
  useEffect(() => {
    if (!activeCode || dynState?.status !== "waiting") return;
    let idleTimer: number | null = null;
    let pausedForIdle = false;

    const onVisibility = () => {
      if (document.visibilityState === "hidden") {
        if (idleTimer) window.clearTimeout(idleTimer);
        idleTimer = window.setTimeout(() => {
          if (channelRef.current) {
            const supabase = getSupabaseBrowserClient();
            const ch = channelRef.current;
            channelRef.current = null;
            pausedForIdle = true;
            wasDisconnectedRef.current = true;
            void supabase.removeChannel(ch);
            setConnected(false);
            setOnlineCount(0);
            setConnLabel("Idle");
          }
        }, 10 * 60 * 1000);
      } else {
        if (idleTimer) {
          window.clearTimeout(idleTimer);
          idleTimer = null;
        }
        if (pausedForIdle) {
          pausedForIdle = false;
          setReconnectNonce((n) => n + 1);
        }
      }
    };

    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      document.removeEventListener("visibilitychange", onVisibility);
      if (idleTimer) window.clearTimeout(idleTimer);
    };
  }, [activeCode, dynState?.status]);

  // Finalize callback passed to isolated CountdownRing (retries on still_open after 500ms)
  const handleFinalize = useCallback(
    (roomCode: string, lotKey: string) => {
      if (finalizeGuardRef.current === lotKey) return;
      finalizeGuardRef.current = lotKey;
      void finalizeLot(roomCode).then((res) => {
        if (res.status === "still_open") {
          finalizeGuardRef.current = null;
          if (finalizeRetryTimerRef.current) window.clearTimeout(finalizeRetryTimerRef.current);
          finalizeRetryTimerRef.current = window.setTimeout(
            () => handleFinalize(roomCode, lotKey),
            500
          );
          return;
        }
        if (res.error) {
          finalizeGuardRef.current = null;
          return;
        }
        void refreshDynamic(roomCode);
      });
    },
    [refreshDynamic]
  );

  // Optimistic BID handler (supports standard next bid and server-validated jump bid)
  const submitBidAmount = useCallback(
    async (amount: number, isJump: boolean) => {
      if (!activeCode || !dynState || pendingBidInFlightRef.current) return;

      const reqId = newRequestId();
      pendingBidInFlightRef.current = true;
      setPendingBid({ amount, requestId: reqId });
      window.setTimeout(() => {
        unlockAudio();
        vibrateLight(18);
        playBidSound(soundRef.current);
      }, 0);

      try {
        const res = await placeBid(activeCode, amount, reqId, isJump);
        if (res.serverNow) syncServerClock(res.serverNow);

        if (res.error) {
          if (res.outbid && typeof res.bid === "number") {
            showInfo(res.error);
            if (typeof res.bidSeq === "number" && res.bidSeq > localBidSeqRef.current) {
              localBidSeqRef.current = res.bidSeq;
            }
            setDynState((prev) =>
              prev
                ? {
                    ...prev,
                    bid: res.bid ?? prev.bid,
                    leader: res.leader ?? prev.leader,
                    leaderName: res.leaderName ?? prev.leaderName,
                    next: res.next ?? res.expected ?? prev.next,
                    bidSeq: res.bidSeq ?? prev.bidSeq,
                    lotEndsAt: res.lotEndsAt ?? prev.lotEndsAt,
                    serverNow: res.serverNow ?? prev.serverNow,
                  }
                : prev
            );
          } else {
            showError(res.error);
          }
          return;
        }

        showInfo("");
        if (typeof res.bidSeq === "number" && res.bidSeq > localBidSeqRef.current) {
          localBidSeqRef.current = res.bidSeq;
        }
        prevBidRef.current = res.bid ?? amount;
        setDynState((prev) => {
          if (!prev) return prev;
          const nextBids = res.bidEntry
            ? [res.bidEntry, ...(prev.lotBids ?? []).filter((b) => b.id !== res.bidEntry!.id)].slice(0, 10)
            : prev.lotBids;
          return {
            ...prev,
            bid: res.bid ?? amount,
            leader: res.leader ?? prev.mine,
            leaderName: res.leaderName ?? displayName ?? prev.leaderName,
            next: res.next ?? prev.next,
            bidSeq: res.bidSeq ?? prev.bidSeq,
            lotEndsAt: res.lotEndsAt ?? prev.lotEndsAt,
            serverNow: res.serverNow ?? prev.serverNow,
            lotBids: nextBids,
          };
        });
        if (res.chatPatch?.message) {
          appendOrReplaceChat(res.chatPatch.message, res.chatPatch.replaced);
        }
      } catch (err) {
        showError(err instanceof Error ? err.message : "Network error submitting bid.");
      } finally {
        pendingBidInFlightRef.current = false;
        setPendingBid(null);
      }
    },
    [activeCode, appendOrReplaceChat, displayName, dynState, showError, showInfo, syncServerClock]
  );

  const handleBid = useCallback(() => {
    if (!dynState) return;
    void submitBidAmount(dynState.next, false);
  }, [dynState, submitBidAmount]);

  const handleJumpBid = useCallback(
    (amount: number) => {
      void submitBidAmount(amount, true);
    },
    [submitBidAmount]
  );

  const handleStartAccelerated = useCallback(async () => {
    if (!activeCode) return;
    setActionBusy(true);
    try {
      const res = await startAcceleratedRound(activeCode);
      if (res.error) showError(res.error);
      else showInfo(`Accelerated Round ${res.roundNumber} started!`);
      await refreshDynamic(activeCode);
      const st = await getRoomStaticState(activeCode);
      setStaticState(st);
    } finally {
      setActionBusy(false);
    }
  }, [activeCode, refreshDynamic, showError, showInfo]);

  const handlePass = useCallback(async () => {
    if (!activeCode) return;
    setActionBusy(true);
    try {
      const res = await markNotInterested(activeCode);
      if (res.error) showError(res.error);
      else showInfo(res.closed ? res.message || "Lot closed" : "Marked Not interested for this lot");
      if (res.closed) await refreshDynamic(activeCode);
    } finally {
      setActionBusy(false);
    }
  }, [activeCode, refreshDynamic, showError, showInfo]);

  const handleSaveName = async (e: React.FormEvent) => {
    e.preventDefault();
    unlockAudio();
    const err = validateDisplayName(nameDraft);
    if (err) {
      setNameErr(err);
      return;
    }
    setActionBusy(true);
    setNameErr("");
    try {
      const clean = nameDraft.trim();
      setDisplayName(clean);
      window.localStorage.setItem(NAME_STORAGE_KEY, clean);
      setEditingName(false);
      const res = await setProfileName(clean);
      if (res.error) showError(res.error);
      if (activeCode) scheduleRefresh(activeCode);
    } finally {
      setActionBusy(false);
    }
  };

  const enterRoomCode = useCallback((code: string) => {
    setKickedMsg("");
    hasSnapshotRef.current = false;
    prevLotRef.current = null;
    prevBidRef.current = null;
    prevLastRef.current = null;
    localBidSeqRef.current = 0;
    loadedSquadTeamRef.current = null;
    finalizeGuardRef.current = null;
    setStaticState(null);
    setDynState(null);
    setMySquad([]);
    setFullResultsTeams(null);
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
  }, []);

  const handleCreate = useCallback(
    async (opts: {
      mode: AuctionMode;
      roomName: string;
      isPrivate: boolean;
      preset: RulePresetKey;
      rules: MegaRulesInput;
      includeClassic: boolean;
    }) => {
      unlockAudio();
      const roomErr = validateRoomName(opts.roomName);
      if (roomErr) {
        showError(roomErr);
        return;
      }
      setActionBusy(true);
      showInfo("");
      try {
        const res = await createRoom({
          mode: opts.mode,
          isPrivate: opts.isPrivate,
          hostName: displayName || undefined,
          roomName: opts.roomName.trim(),
          preset: opts.mode === "mega" ? opts.preset : "custom",
          rules: opts.rules,
          includeClassic: opts.includeClassic,
        });
        if (res.error || !res.code) showError(res.error || "Could not create room");
        else enterRoomCode(res.code);
      } finally {
        setActionBusy(false);
      }
    },
    [displayName, enterRoomCode, showError, showInfo]
  );

  const handleQuickPlay = useCallback(
    async (mode: AuctionMode) => {
      unlockAudio();
      setActionBusy(true);
      showInfo("");
      try {
        const res = await quickPlay(mode, displayName || undefined);
        if (res.error || !res.code) showError(res.error || "Could not find or create a public room");
        else enterRoomCode(res.code);
      } finally {
        setActionBusy(false);
      }
    },
    [displayName, enterRoomCode, showError, showInfo]
  );

  const handleJoinCode = useCallback(
    async (targetCode: string, asSpectator = false) => {
      unlockAudio();
      const trimmed = targetCode.trim();
      if (!/^\d{6}$/.test(trimmed)) {
        showError("Enter a valid 6-digit room code.");
        return;
      }
      setActionBusy(true);
      showInfo("");
      try {
        const res = await joinRoom(trimmed, asSpectator);
        if (res.error || !res.code) showError(res.error || "Could not join room");
        else enterRoomCode(res.code);
      } finally {
        setActionBusy(false);
      }
    },
    [enterRoomCode, showError, showInfo]
  );

  const handleLeave = useCallback(async () => {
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
    setMessages([]);
    setUnreadChat(0);
    setMobileTab("auction");
    setActiveCode(null);
    setDynState(null);
    setStaticState(null);
    setMySquad([]);
    setFullResultsTeams(null);
    showInfo("");
  }, [activeCode, showInfo]);

  const handleKick = useCallback(
    async (targetUserId: string, name: string) => {
      if (!activeCode) return;
      setActionBusy(true);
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
        await refreshDynamic(activeCode);
      } finally {
        setActionBusy(false);
      }
    },
    [activeCode, refreshDynamic, showError, showInfo]
  );

  const handleSendChat = useCallback(
    async (text: string): Promise<string | null> => {
      if (!activeCode) return "Not in a room.";
      const res = await sendChatMessage(activeCode, text);
      if (res.error) return res.error;
      const list = await getChatMessages(activeCode, 100);
      setMessages(list);
      return null;
    },
    [activeCode]
  );

  const handleReact = useCallback((symbol: string) => {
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
  }, []);

  const handleRematch = useCallback(async () => {
    if (!activeCode) return;
    setActionBusy(true);
    try {
      const res = await rematchRoom(activeCode);
      if (res.error || !res.code) showError(res.error || "Could not create rematch");
      else enterRoomCode(res.code);
    } finally {
      setActionBusy(false);
    }
  }, [activeCode, enterRoomCode, showError]);

  // Desktop keyboard shortcuts (Space/B bid, P pass, S star) when not typing
  useEffect(() => {
    if (!dynState || dynState.status !== "live") return;
    const onKey = (e: KeyboardEvent) => {
      const target = e.target as HTMLElement | null;
      if (target && (target.tagName === "INPUT" || target.tagName === "TEXTAREA" || target.tagName === "SELECT" || target.isContentEditable)) {
        return;
      }
      if (showPoolSearch || inspectTeam) return;
      if (e.metaKey || e.ctrlKey || e.altKey) return;
      const key = e.key.toLowerCase();
      if (key === " " || key === "b") {
        e.preventDefault();
        if (!pendingBidInFlightRef.current && !actionBusy && !dynState.isPaused && dynState.myRole !== "spectator" && dynState.mine && dynState.leader !== dynState.mine && !(dynState.optedOutTeams ?? []).includes(dynState.mine)) {
          void handleBid();
        }
      } else if (key === "p") {
        e.preventDefault();
        if (!pendingBidInFlightRef.current && !actionBusy && !dynState.isPaused && dynState.myRole !== "spectator" && dynState.mine && dynState.leader !== dynState.mine && !(dynState.optedOutTeams ?? []).includes(dynState.mine)) {
          void handlePass();
        }
      } else if (key === "s" && dynState.player) {
        e.preventDefault();
        toggleShortlist(dynState.player.id);
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [dynState, actionBusy, showPoolSearch, inspectTeam, handleBid, handlePass, toggleShortlist]);

  const activeRules = staticState?.rules ?? DEFAULT_RULES;
  const mineTeam: TeamView | null = useMemo(
    () => dynState?.teams.find((t) => t.id === dynState.mine) ?? null,
    [dynState?.teams, dynState?.mine]
  );

  const maxAffordableBid = useMemo(
    () => (mineTeam ? computeSquadNeeds(mineTeam, activeRules, mySquad).maxAffordableBid : 0),
    [mineTeam, activeRules, mySquad]
  );

  const optedOutTeams = dynState?.optedOutTeams ?? [];
  const isMyTeamOptedOut = !!(mineTeam && optedOutTeams.includes(mineTeam.id));
  const isLeaderMine = !!(dynState?.leader && dynState.mine && dynState.leader === dynState.mine);
  const isSpectator = dynState?.myRole === "spectator";
  const takenCount = useMemo(
    () => dynState?.teams.filter((t) => t.taken).length ?? 0,
    [dynState?.teams]
  );

  const connState: "ok" | "idle" | "err" = isOffline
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

  const isBidPending = pendingBid !== null;
  const dockCanBid =
    !isBidPending &&
    !actionBusy &&
    !isSpectator &&
    !!mineTeam &&
    !dynState?.isPaused &&
    !isLeaderMine &&
    !isMyTeamOptedOut &&
    !timerExpired;

  // Name gate
  if (authReady && (!displayName || editingName)) {
    return (
      <>
        <HeaderBar
          sound={sound}
          onUpdateSound={updateSound}
          displayName={displayName}
          onEditName={() => {}}
          connState={connState}
          statusText={statusText}
          roomCode={null}
          onBrandClick={() => {}}
        />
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
                <button type="submit" className="btn-primary" disabled={actionBusy}>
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
      <div
        className="sr-only"
        aria-live="assertive"
        style={{ position: "absolute", width: 1, height: 1, overflow: "hidden" }}
      >
        {liveAnnounce}
      </div>

      <HeaderBar
        sound={sound}
        onUpdateSound={updateSound}
        displayName={displayName}
        onEditName={() => {
          if (displayName) {
            setNameDraft(displayName);
            setNameErr("");
            setEditingName(true);
          }
        }}
        connState={connState}
        statusText={statusText}
        roomCode={dynState?.code}
        onBrandClick={() => {
          if (dynState) void handleLeave();
        }}
      />

      {isOffline && (
        <div className="banner-offline" role="alert">
          You are offline — non-bid actions will sync when your connection returns.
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
        {loadingRoom && !dynState && (
          <div className="lobby is-skeleton">
            <div className="skeleton-line" />
            <div className="skeleton-line short" />
            <div className="skeleton-line" />
          </div>
        )}

        {!dynState && !loadingRoom && roomCheckDone && (
          <HomeView
            authReady={authReady}
            busy={actionBusy}
            codeInput={codeInput}
            onCodeInputChange={setCodeInput}
            publicRooms={publicRooms}
            onRefreshLobbies={() => void refreshLobbies()}
            onCreate={(o) => void handleCreate(o)}
            onQuickPlay={(m) => void handleQuickPlay(m)}
            onJoinCode={(c, s) => void handleJoinCode(c, s)}
          />
        )}

        {dynState?.status === "waiting" && (
          <LobbyView
            code={dynState.code}
            roomName={dynState.roomName || staticState?.roomName || `Room ${dynState.code}`}
            isPrivate={dynState.isPrivate ?? true}
            isHost={dynState.isHost}
            hostId={dynState.hostId}
            myUserId={userId}
            myRole={dynState.myRole || "player"}
            myReady={Boolean(dynState.myReady)}
            hasMineTeam={Boolean(mineTeam)}
            busy={actionBusy}
            rules={activeRules}
            teams={dynState.teams}
            members={dynState.members ?? []}
            spectators={dynState.spectators ?? []}
            messages={messages}
            onToggleVisibility={() =>
              void setRoomVisibility(dynState.code, !(dynState.isPrivate ?? true)).then((res) => {
                if (res.error) showError(res.error);
                return refreshDynamic(dynState.code);
              })
            }
            onPickTeam={(tid) =>
              void pickTeam(dynState.code, tid).then((res) => {
                if (res.error) showError(res.error);
                return refreshDynamic(dynState.code);
              })
            }
            onToggleReady={() => {
              const targetReady = !dynState.myReady;
              const run = () =>
                setReady(dynState.code, targetReady).then((res) => {
                  if (res.error) showError(res.error);
                  return refreshDynamic(dynState.code);
                });
              if (isOffline) {
                offlineQueueRef.current.push(run);
                showInfo("Offline — Ready toggle queued for reconnect.");
              } else {
                void run();
              }
            }}
            onLeave={() => void handleLeave()}
            onStartAuction={() =>
              void startAuction(dynState.code).then((res) => {
                if (res.error) showError(res.error);
                return refreshDynamic(dynState.code);
              })
            }
            onTransferHost={(uid) =>
              void transferHost(dynState.code, uid).then((res) => {
                if (res.error) showError(res.error);
                return refreshDynamic(dynState.code);
              })
            }
            onKick={(uid, nm) => void handleKick(uid, nm)}
            onSendChat={handleSendChat}
            onReact={handleReact}
          />
        )}

        {dynState?.status === "live" && (
          <section>
            <div className="ticker">
              <span className={`live-pill ${dynState.isPaused ? "is-paused" : ""}`}>
                {dynState.isPaused ? "Paused" : "Live"}
              </span>
              <span className="ticker-lot num">
                Lot {dynState.lot + 1} / {dynState.total}
              </span>
              {dynState.currentSet && (
                <>
                  <span className="ticker-sep" aria-hidden="true" />
                  <span className="ticker-set">{dynState.currentSet.name}</span>
                </>
              )}
              <span className="ticker-sep" aria-hidden="true" />
              <span className={`ticker-last ${dynState.last?.startsWith("SOLD:") ? "is-sold" : ""}`}>
                {dynState.last || dynState.roomName || "Opening lot"}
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
                Squad{mineTeam ? ` (${mineTeam.squadCount ?? mySquad.length})` : ""}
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
              <FranchiseList
                teams={dynState.teams}
                takenCount={takenCount}
                maxSquad={activeRules.maxSquad}
                leader={dynState.leader}
                hostId={dynState.hostId}
                myUserId={userId}
                isHost={dynState.isHost}
                optedOutTeams={optedOutTeams}
                onKick={(uid, nm) => void handleKick(uid, nm)}
                onInspectTeam={(t) => setInspectTeam(t)}
              />

              <BidStage
                roomCode={dynState.code}
                lot={dynState.lot}
                roundNumber={dynState.roundNumber ?? 1}
                unsoldCount={dynState.unsoldCount ?? 0}
                player={dynState.player}
                upcomingPlayers={dynState.upcomingPlayers ?? []}
                bid={dynState.bid}
                next={dynState.next}
                leader={dynState.leader}
                leaderName={dynState.leaderName ?? null}
                lotEndsAt={dynState.lotEndsAt}
                isPaused={Boolean(dynState.isPaused)}
                pausedRemainingMs={dynState.pausedRemainingMs ?? null}
                rules={activeRules}
                mineTeam={mineTeam}
                isHost={dynState.isHost}
                isSpectator={isSpectator}
                isMyTeamOptedOut={isMyTeamOptedOut}
                isLeaderMine={isLeaderMine}
                isBidPending={isBidPending}
                pendingAmount={pendingBid?.amount ?? null}
                actionBusy={actionBusy}
                timerExpired={timerExpired}
                maxAffordableBid={maxAffordableBid}
                isStarred={Boolean(dynState.player && shortlist.includes(dynState.player.id))}
                shortlistIds={shortlist}
                stampText={stampText}
                floatingReactions={floatingReactions}
                lotBids={dynState.lotBids ?? []}
                clockOffsetRef={clockOffsetRef}
                soundRef={soundRef}
                dockSubRef={dockSubRef}
                onToggleStar={toggleShortlist}
                onOpenSearch={() => setShowPoolSearch(true)}
                onBid={() => void handleBid()}
                onJumpBid={(amt) => void handleJumpBid(amt)}
                onPass={() => void handlePass()}
                onPauseToggle={() =>
                  void (dynState.isPaused
                    ? resumeAuction(dynState.code)
                    : pauseAuction(dynState.code)
                  ).then((res) => {
                    if (res.error) showError(res.error);
                    return refreshDynamic(dynState.code);
                  })
                }
                onSkip={() =>
                  void skipLot(dynState.code).then((res) => {
                    if (res.error) showError(res.error);
                    return refreshDynamic(dynState.code);
                  })
                }
                onStartAccelerated={() => void handleStartAccelerated()}
                onEndAuction={() =>
                  void endAuction(dynState.code).then((res) => {
                    if (res.error) showError(res.error);
                    return refreshDynamic(dynState.code);
                  })
                }
                onExpiredStateChange={setTimerExpired}
                onFinalize={handleFinalize}
              />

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
                  <SetsLogPanel
                    lot={dynState.lot}
                    currentSet={dynState.currentSet}
                    playerSets={staticState?.playerSets ?? []}
                    salesLog={dynState.salesLog ?? []}
                    teams={dynState.teams}
                  />
                </div>

                <div className="rpanel rpanel-squad">
                  <SquadPanel
                    mineTeam={mineTeam}
                    mySquad={mySquad}
                    loadingSquad={loadingSquad}
                    rules={activeRules}
                  />
                </div>
              </aside>
            </div>
          </section>
        )}

        {dynState?.status === "done" && (
          <ResultsView
            code={dynState.code}
            roomName={dynState.roomName || staticState?.roomName || `Room ${dynState.code}`}
            modeLabel={activeRules.label}
            rules={activeRules}
            results={dynState.results || []}
            unclaimedResults={dynState.unclaimedResults || []}
            awards={dynState.awards || []}
            teams={fullResultsTeams || dynState.teams}
            salesLog={dynState.salesLog || []}
            mineTeamId={dynState.mine}
            isHost={dynState.isHost}
            unsoldCount={dynState.unsoldCount ?? 0}
            rematchCode={dynState.rematchCode}
            onStartAccelerated={() => void handleStartAccelerated()}
            onRematch={() => void handleRematch()}
            onJoinRematch={(c) => void handleJoinCode(c, false)}
            onNewRoom={() => void handleLeave()}
            onHome={() => void handleLeave()}
            busy={actionBusy}
          />
        )}
      </main>

      {dynState?.status === "live" && mineTeam && !isSpectator && (
        <div className="dock">
          <div className="dock-info">
            <div className="dock-price num">
              {formatMoney(isBidPending ? pendingBid.amount : dynState.bid || dynState.player?.base || 0)}
            </div>
            <div className="dock-sub num" ref={dockSubRef}>
              --
            </div>
          </div>
          <button
            type="button"
            className="dock-pass"
            onClick={() => void handlePass()}
            disabled={isBidPending || actionBusy || dynState.isPaused || isLeaderMine || isMyTeamOptedOut}
          >
            {isMyTeamOptedOut ? "Out" : "Pass"}
          </button>
          <button
            type="button"
            className={`btn-primary dock-btn ${isBidPending ? "is-pending" : ""}`}
            onClick={() => void handleBid()}
            disabled={!dockCanBid}
          >
            {isBidPending
              ? `Bidding ${formatMoney(pendingBid.amount)}...`
              : dynState.isPaused
                ? "Paused"
                : isMyTeamOptedOut
                  ? "Opted out"
                  : isLeaderMine
                    ? "Leading"
                    : timerExpired
                      ? "Closing..."
                      : `Bid ${formatMoney(dynState.next)}`}
          </button>
        </div>
      )}
      {inspectTeam && dynState && (
        <TeamSquadModal
          roomCode={dynState.code}
          team={inspectTeam}
          rules={activeRules}
          onClose={() => setInspectTeam(null)}
        />
      )}

      {showPoolSearch && dynState && (
        <PlayerSearchDrawer
          mode={dynState.mode}
          shortlist={shortlist}
          onToggleStar={toggleShortlist}
          onClose={() => setShowPoolSearch(false)}
        />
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
