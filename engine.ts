export type Role = "BAT" | "BOWL" | "AR" | "WK";
export type Player = { id: number; name: string; role: Role; overseas: boolean; base: number; rating: number };
export type Team = { id: string; owner?: string; purse: number; squad: (Player & { price: number })[] };
export type Room = { code: string; host: string; status: "waiting" | "live" | "done"; teams: Team[];
  pool: Player[]; lot: number; bid: number; leader?: string; endsAt: number };

export const RULES = { purse: 12000, minSquad: 18, maxSquad: 25, maxOverseas: 8, minBase: 30, timer: 15000, extend: 5000 };
const IDS = ["CSK","DC","GT","KKR","LSG","MI","PBKS","RR","RCB","SRH"];
const ROLES: Role[] = ["BAT","BOWL","AR","BOWL","BAT","WK"];

// Fictional demo players. Replace with verified, sourced data.
export const demoPool = (): Player[] => Array.from({ length: 60 }, (_, i) => ({
  id: i, name: `Demo Player ${i + 1}`, role: ROLES[i % 6], overseas: i % 4 === 0,
  base: [200, 100, 50, 30][i % 4], rating: 50 + ((i * 37) % 46) }));

export const newRoom = (code: string, host: string): Room => ({ code, host, status: "waiting",
  teams: IDS.map(id => ({ id, purse: RULES.purse, squad: [] })), pool: demoPool(), lot: 0, bid: 0, endsAt: 0 });

export const nextBid = (r: Room) => !r.leader ? r.pool[r.lot].base
  : r.bid + (r.bid < 100 ? 5 : r.bid < 200 ? 10 : r.bid < 500 ? 20 : 25);

export function placeBid(r: Room, teamId: string, amount: number, now: number): string | null {
  const t = r.teams.find(x => x.id === teamId);
  if (r.status !== "live" || now >= r.endsAt) return "Bidding is closed";
  if (!t) return "Pick a franchise first";
  if (r.leader === teamId) return "You already hold the highest bid";
  if (amount !== nextBid(r)) return "The price moved. Bid again";
  const p = r.pool[r.lot];
  if (t.squad.length >= RULES.maxSquad) return "Squad is full";
  if (p.overseas && t.squad.filter(x => x.overseas).length >= RULES.maxOverseas) return "Overseas limit reached";
  const reserve = Math.max(0, RULES.minSquad - t.squad.length - 1) * RULES.minBase;
  if (t.purse - amount < reserve) return "Keep enough purse to fill your minimum squad";
  r.bid = amount; r.leader = teamId;
  if (r.endsAt - now < RULES.extend) r.endsAt = now + RULES.extend;
  return null;
}

export function closeLot(r: Room, now: number): string {
  const p = r.pool[r.lot], t = r.teams.find(x => x.id === r.leader);
  if (t) { t.purse -= r.bid; t.squad.push({ ...p, price: r.bid }); }
  const msg = t ? `SOLD: ${p.name} to ${t.id} for ₹${r.bid}L` : `UNSOLD: ${p.name}`;
  r.lot++; r.bid = 0; r.leader = undefined; r.endsAt = now + RULES.timer;
  if (r.lot >= r.pool.length) r.status = "done";
  return msg;
}

export function rank(teams: Team[]) {
  return teams.map(t => {
    const top = (roles: Role[]) => t.squad.filter(p => roles.includes(p.role))
      .map(p => p.rating).sort((a, b) => b - a).slice(0, 5).reduce((a, b) => a + b, 0) / 5;
    const need: [Role, number][] = [["WK",2],["BAT",5],["AR",3],["BOWL",6]];
    const batting = top(["BAT","WK","AR"]), bowling = top(["BOWL","AR"]);
    const balance = need.reduce((s, [role, n]) => s + Math.min(t.squad.filter(p => p.role === role).length, n), 0) / 16 * 100;
    const depth = t.squad.slice().sort((a, b) => b.rating - a.rating).slice(11, 18).reduce((s, p) => s + p.rating, 0) / 7;
    const score = +(0.3 * batting + 0.3 * bowling + 0.3 * balance + 0.1 * depth).toFixed(1);
    return { id: t.id, score, batting: Math.round(batting), bowling: Math.round(bowling),
      balance: Math.round(balance), depth: Math.round(depth), purse: t.purse };
  }).sort((a, b) => b.score - a.score || b.purse - a.purse || a.id.localeCompare(b.id));
}
