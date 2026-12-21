import express from "express";
import { createServer } from "http";
import { Server } from "socket.io";
import { randomInt, randomUUID } from "crypto";
import { readFileSync } from "fs";
import { resolve } from "path";
import * as E from "./engine";

// Load and strictly validate official IPL 2027 pre-auction dataset on startup
let ipl2027Data: E.Ipl2027Dataset | null = null;
let ipl2027LoadError: string | null = null;

try {
  const rawText = readFileSync(resolve(process.cwd(), "data/ipl2027.json"), "utf8");
  const parsed = JSON.parse(rawText);
  const res = E.validateIpl2027Dataset(parsed);
  if (res.error || !res.data) {
    ipl2027LoadError = res.error ?? "Invalid IPL 2027 dataset.";
    console.warn(`[IPL 2027] Dataset validation failed: ${ipl2027LoadError}`);
  } else {
    ipl2027Data = res.data;
    console.log(
      `[IPL 2027] Loaded pre-auction dataset (${res.data.teams.length} teams, ${res.data.pool.length} pool players, fetched ${res.data.fetchedAt}, partial=${res.data.partial}).`
    );
  }
} catch (err) {
  ipl2027LoadError = err instanceof Error ? err.message : "Could not read data/ipl2027.json";
  console.warn(`[IPL 2027] Dataset unavailable: ${ipl2027LoadError}`);
}

const app = express();
app.use(express.static("public"));
const http = createServer(app), io = new Server(http);
const rooms = new Map<string, E.Room>(), feed = new Map<string, string>();
const socketMeta = new Map<string, { token: string; code: string }>();

const getOnlineTokens = (roomCode: string): Set<string> => {
  const out = new Set<string>();
  const adapterRoom = io.sockets.adapter.rooms.get(roomCode);
  if (!adapterRoom) return out;
  for (const sid of adapterRoom) {
    const meta = socketMeta.get(sid);
    if (meta) out.add(meta.token);
  }
  return out;
};

const emitLobbies = () => io.emit("lobbies", E.listPublicRooms(rooms.values()));

const view = (r: E.Room) => {
  const ranked = r.status === "done" ? E.rankTeams(r.teams) : null;
  return {
    code: r.code,
    mode: r.mode,
    isPublic: r.isPublic,
    hostName: r.hostName,
    hostDisconnected: r.hostDisconnectedAt !== undefined,
    rules: r.rules,
    dataMeta: r.dataMeta ?? null,
    free: E.freeFranchises(r),
    taken: E.takenFranchises(r),
    online: getOnlineTokens(r.code).size,
    status: r.status,
    lot: r.lot,
    total: r.pool.length,
    player: r.pool[r.lot],
    bid: r.bid,
    leader: r.leader,
    next: r.status === "live" ? E.nextBid(r) : 0,
    left: Math.max(0, r.endsAt - Date.now()),
    last: feed.get(r.code),
    teams: r.teams.map(({ owner, ...t }) => ({ ...t, taken: !!owner })),
    results: ranked,
    awards: ranked ? E.computeAwards(r.teams, ranked) : null,
  };
};

const push = (r: E.Room) => io.to(r.code).emit("state", view(r));

const generateCode = (): string => {
  let c: string;
  do c = String(randomInt(100000, 1000000)); while (rooms.has(c));
  return c;
};

io.on("connection", s => {
  const token = String(s.handshake.auth.token || randomUUID());
  let code = "";
  socketMeta.set(s.id, { token, code: "" });

  s.emit("lobbies", E.listPublicRooms(rooms.values()));
  s.emit("meta", {
    ipl2027Ready: !!ipl2027Data,
    ipl2027Partial: ipl2027Data?.partial ?? false,
    ipl2027Error: ipl2027LoadError,
    ipl2027PoolCount: ipl2027Data?.pool.length ?? 0,
    ipl2027FetchedAt: ipl2027Data?.fetchedAt ?? null,
    defaultMegaRules: E.DEFAULT_MEGA_RULES,
    scoreWeights: E.DEFAULT_SCORE_WEIGHTS,
  });

  const leaveCurrent = () => {
    if (!code) return;
    const prev = code;
    s.leave(prev);
    code = "";
    socketMeta.set(s.id, { token, code: "" });
    const prevRoom = rooms.get(prev);
    if (prevRoom) {
      const online = getOnlineTokens(prev);
      if (online.size === 0) prevRoom.lastActivityAt = Date.now();
      E.reconcileHost(prevRoom, online, Date.now());
      push(prevRoom);
    }
  };

  const enter = (c: string) => {
    if (code && code !== c) leaveCurrent();
    code = c;
    socketMeta.set(s.id, { token, code: c });
    s.join(c);
    const r = rooms.get(c);
    if (r) {
      r.lastActivityAt = Date.now();
      E.reconcileHost(r, getOnlineTokens(c), Date.now());
    }
  };

  const on = (ev: string, fn: (arg: any) => string | null, opts?: { lobbyChanged?: boolean }) =>
    s.on(ev, (arg, ack) => {
      let error: string | null;
      try { error = fn(arg); } catch { error = "Invalid request"; }
      const r = rooms.get(code);
      if (typeof ack === "function") {
        ack({
          error,
          code,
          mine: r?.teams.find(t => t.owner === token)?.id,
          host: r?.host === token,
          isPublic: r?.isPublic ?? false,
          mode: r?.mode,
        });
      }
      if (r && !error) push(r);
      if (!error && opts?.lobbyChanged) emitLobbies();
    });

  on("create", (raw) => {
    const opts = typeof raw === "object" && raw !== null ? raw : {};
    const mode = E.normalizeMode(opts.mode);

    if (mode === "ipl2027") {
      if (!ipl2027Data) {
        return `IPL 2027 dataset is unavailable: ${ipl2027LoadError ?? "missing data/ipl2027.json"}`;
      }
      const c = generateCode();
      const room = E.newRoom(c, token, {
        mode: "ipl2027",
        isPublic: Boolean(opts.isPublic),
        hostName: opts.hostName,
        ipl2027Data,
        now: Date.now(),
      });
      rooms.set(c, room);
      enter(c);
      return null;
    }

    const validated = E.validateMegaRules(opts.rules);
    if (validated.error) return validated.error;

    const c = generateCode();
    const room = E.newRoom(c, token, {
      mode: "mega",
      isPublic: Boolean(opts.isPublic),
      hostName: opts.hostName,
      megaRules: opts.rules,
      now: Date.now(),
    });
    rooms.set(c, room);
    enter(c);
    return null;
  }, { lobbyChanged: true });

  on("join", (c) => {
    const normalized = String(c ?? "").trim();
    if (!/^\d{6}$/.test(normalized)) {
      return "Enter a valid 6-digit room code.";
    }
    const r = rooms.get(normalized);
    const err = E.validateJoin(r, token);
    if (err) return err;
    enter(r!.code);
    return null;
  });

  on("quickPlay", (raw) => {
    const opts = typeof raw === "object" && raw !== null ? raw : {};
    const requestedMode = opts.mode === "ipl2027" || opts.mode === "mega" ? opts.mode : undefined;
    const match = E.findQuickPlayRoom(rooms.values(), requestedMode);
    if (match) {
      enter(match.code);
      return null;
    }
    const mode: E.Mode = requestedMode ?? "mega";
    if (mode === "ipl2027" && !ipl2027Data) {
      return `IPL 2027 dataset is unavailable: ${ipl2027LoadError ?? "missing data/ipl2027.json"}`;
    }
    const c = generateCode();
    const room = E.newRoom(c, token, {
      mode,
      isPublic: true,
      hostName: opts.hostName,
      ipl2027Data: mode === "ipl2027" ? ipl2027Data ?? undefined : undefined,
      now: Date.now(),
    });
    rooms.set(c, room);
    enter(c);
    return null;
  }, { lobbyChanged: true });

  on("visibility", (isPublic) => {
    const r = rooms.get(code);
    if (!r || r.host !== token || r.status !== "waiting") return "Only the host can change room visibility.";
    r.isPublic = Boolean(isPublic);
    r.lastActivityAt = Date.now();
    return null;
  }, { lobbyChanged: true });

  s.on("lobbies", (ack) => {
    if (typeof ack === "function") ack(E.listPublicRooms(rooms.values()));
  });

  s.on("leaveRoom", (ack) => {
    leaveCurrent();
    emitLobbies();
    if (typeof ack === "function") ack({ error: null });
  });

  on("pick", (id) => {
    const r = rooms.get(code), t = r?.teams.find(x => x.id === id);
    if (!r || !t || r.status !== "waiting") return "Cannot pick a franchise right now.";
    if (t.owner && t.owner !== token) return "That franchise is already taken.";
    r.teams.forEach(x => { if (x.owner === token) x.owner = undefined; });
    t.owner = token;
    r.lastActivityAt = Date.now();
    return null;
  }, { lobbyChanged: true });

  on("start", () => {
    const r = rooms.get(code);
    if (!r || r.host !== token || r.status !== "waiting") return "Only the host can start.";
    if (r.teams.filter(t => t.owner).length < 2) return "Two franchises are needed to start.";
    r.status = "live";
    r.endsAt = Date.now() + r.rules.timer;
    r.lastActivityAt = Date.now();
    return null;
  }, { lobbyChanged: true });

  on("bid", (amount) => {
    const r = rooms.get(code);
    if (!r) return "Join a room first.";
    return E.placeBid(r, r.teams.find(t => t.owner === token)?.id ?? "", amount, Date.now());
  });

  on("end", () => {
    const r = rooms.get(code);
    if (!r || r.host !== token || r.status !== "live") return "Only the host can end the auction.";
    r.status = "done";
    r.lastActivityAt = Date.now();
    return null;
  });

  s.on("disconnect", () => {
    const prev = code;
    socketMeta.delete(s.id);
    if (!prev) return;
    const r = rooms.get(prev);
    if (!r) return;
    const online = getOnlineTokens(prev);
    if (online.size === 0) r.lastActivityAt = Date.now();
    const res = E.reconcileHost(r, online, Date.now());
    if (res.changed) push(r);
    if (r.isPublic && r.status === "waiting") emitLobbies();
  });
});

setInterval(() => {
  const now = Date.now();
  let lobbyDirty = false;
  for (const [c, r] of rooms.entries()) {
    const online = getOnlineTokens(c);
    if (online.size > 0) {
      const res = E.reconcileHost(r, online, now);
      if (res.changed) {
        if (res.transferredTo) {
          feed.set(c, `Host transferred to ${r.hostName}`);
        }
        push(r);
        if (r.isPublic && r.status === "waiting") lobbyDirty = true;
      }
    }

    if (r.status === "live" && now >= r.endsAt) {
      feed.set(c, E.closeLot(r, now));
      push(r);
      if (r.status === "done") lobbyDirty = true;
    }

    if (E.shouldRemoveRoom(r, online.size, now)) {
      const wasPublicWaiting = r.isPublic && r.status === "waiting";
      rooms.delete(c);
      feed.delete(c);
      if (wasPublicWaiting) lobbyDirty = true;
    }
  }
  if (lobbyDirty) emitLobbies();
}, 200);

http.listen(Number(process.env.PORT) || 3000, () => console.log("Auction Arena: http://localhost:3000"));
