import express from "express";
import { createServer } from "http";
import { Server } from "socket.io";
import { randomInt, randomUUID } from "crypto";
import * as E from "./engine";

const app = express(); app.use(express.static("public"));
const http = createServer(app), io = new Server(http);
const rooms = new Map<string, E.Room>(), feed = new Map<string, string>();

const view = (r: E.Room) => ({ code: r.code, status: r.status, lot: r.lot, total: r.pool.length,
  player: r.pool[r.lot], bid: r.bid, leader: r.leader, next: r.status === "live" ? E.nextBid(r) : 0,
  left: Math.max(0, r.endsAt - Date.now()), last: feed.get(r.code),
  teams: r.teams.map(({ owner, ...t }) => ({ ...t, taken: !!owner })),
  results: r.status === "done" ? E.rank(r.teams) : null });
const push = (r: E.Room) => io.to(r.code).emit("state", view(r));

io.on("connection", s => {
  const token = String(s.handshake.auth.token || randomUUID());
  let code = "";
  const on = (ev: string, fn: (arg: any) => string | null) => s.on(ev, (arg, ack) => {
    let error: string | null;
    try { error = fn(arg); } catch { error = "Invalid request"; }
    const r = rooms.get(code);
    if (typeof ack === "function") ack({ error, code, mine: r?.teams.find(t => t.owner === token)?.id, host: r?.host === token });
    if (r && !error) push(r);
  });
  const enter = (c: string) => { if (code) s.leave(code); code = c; s.join(c); };
  on("create", () => {
    let c: string;
    do c = String(randomInt(100000, 1000000)); while (rooms.has(c));
    rooms.set(c, E.newRoom(c, token)); enter(c); return null;
  });
  on("join", c => {
    const r = rooms.get(String(c));
    if (!r) return "No room with that code";
    if (r.status !== "waiting" && !r.teams.some(t => t.owner === token)) return "Auction already started";
    enter(r.code); return null;
  });
  on("pick", id => {
    const r = rooms.get(code), t = r?.teams.find(x => x.id === id);
    if (!r || !t || r.status !== "waiting") return "Cannot pick now";
    if (t.owner && t.owner !== token) return "Franchise taken";
    r.teams.forEach(x => { if (x.owner === token) x.owner = undefined; });
    t.owner = token; return null;
  });
  on("start", () => {
    const r = rooms.get(code);
    if (!r || r.host !== token || r.status !== "waiting") return "Only the host can start";
    if (r.teams.filter(t => t.owner).length < 2) return "Two franchises are needed";
    r.status = "live"; r.endsAt = Date.now() + E.RULES.timer; return null;
  });
  on("bid", amount => {
    const r = rooms.get(code);
    if (!r) return "Join a room first";
    return E.placeBid(r, r.teams.find(t => t.owner === token)?.id ?? "", amount, Date.now());
  });
  on("end", () => {
    const r = rooms.get(code);
    if (!r || r.host !== token || r.status !== "live") return "Only the host can end";
    r.status = "done"; return null;
  });
});

setInterval(() => rooms.forEach(r => {
  if (r.status === "live" && Date.now() >= r.endsAt) { feed.set(r.code, E.closeLot(r, Date.now())); push(r); }
}), 200);
http.listen(Number(process.env.PORT) || 3000, () => console.log("Auction Arena: http://localhost:3000"));
