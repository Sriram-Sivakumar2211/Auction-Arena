import { escapeCsvCell, formatMoney } from "./format";
import type { ResultRow, RoomRulesView, SquadPlayerView, TeamView } from "./types";

const COUNTRY_CODES: Record<string, string> = {
  india: "IND",
  australia: "AUS",
  england: "ENG",
  "south africa": "SA",
  "new zealand": "NZ",
  "west indies": "WI",
  "sri lanka": "SL",
  afghanistan: "AFG",
  bangladesh: "BAN",
  zimbabwe: "ZIM",
  ireland: "IRE",
  netherlands: "NED",
  scotland: "SCO",
  nepal: "NEP",
  usa: "USA",
  "united states": "USA",
  singapore: "SGP",
  namibia: "NAM",
};

export function getCountryCode(nationality?: string | null, overseas?: boolean): string {
  if (nationality) {
    const key = nationality.trim().toLowerCase();
    if (COUNTRY_CODES[key]) return COUNTRY_CODES[key];
    return nationality.trim().slice(0, 3).toUpperCase();
  }
  return overseas ? "OS" : "IND";
}

export interface BestXISummary {
  players: SquadPlayerView[];
  overseasCount: number;
  roleCounts: { BAT: number; WK: number; AR: number; BOWL: number };
  avgScore: number;
}

/**
 * Picks a deterministic balanced Best Playing XI respecting match-day overseas cap (default 4).
 * Uses rating, falling back to recentFormIndex or neutral prior 50 (never treats null as 0).
 */
export function computeBestPlayingXI(
  squad: SquadPlayerView[],
  maxOverseas = 4
): BestXISummary {
  const rankValue = (p: SquadPlayerView): number => {
    const rating = p.rating ?? 50;
    const form = p.stats?.recentFormIndex ?? rating;
    return rating * 0.7 + form * 0.3;
  };

  const sorted = [...squad].sort((a, b) => {
    const diff = rankValue(b) - rankValue(a);
    if (Math.abs(diff) > 0.001) return diff;
    return a.name.localeCompare(b.name);
  });

  const picked: SquadPlayerView[] = [];
  const pickedIds = new Set<number>();
  let overseasCount = 0;

  const tryAdd = (p: SquadPlayerView) => {
    if (picked.length >= 11 || pickedIds.has(p.id)) return false;
    if (p.overseas && overseasCount >= maxOverseas) return false;
    picked.push(p);
    pickedIds.add(p.id);
    if (p.overseas) overseasCount++;
    return true;
  };

  // Phase 1: role minimums (1 WK, 3 BAT, 1 AR, 3 BOWL)
  for (const [role, minCount] of [
    ["WK", 1],
    ["BAT", 3],
    ["AR", 1],
    ["BOWL", 3],
  ] as const) {
    let added = 0;
    for (const p of sorted) {
      if (added >= minCount) break;
      if (p.role === role && tryAdd(p)) added++;
    }
  }

  // Phase 2: fill remaining slots with highest-ranked eligible players
  for (const p of sorted) {
    if (picked.length >= 11) break;
    tryAdd(p);
  }

  const roleOrder: Record<string, number> = { BAT: 0, WK: 1, AR: 2, BOWL: 3 };
  picked.sort((a, b) => (roleOrder[a.role] ?? 9) - (roleOrder[b.role] ?? 9) || rankValue(b) - rankValue(a));

  const roleCounts = { BAT: 0, WK: 0, AR: 0, BOWL: 0 };
  let sum = 0;
  for (const p of picked) {
    roleCounts[p.role]++;
    sum += rankValue(p);
  }

  return {
    players: picked,
    overseasCount,
    roleCounts,
    avgScore: picked.length > 0 ? Number((sum / picked.length).toFixed(1)) : 0,
  };
}

export interface SquadNeedsSummary {
  total: number;
  minSquad: number;
  maxSquad: number;
  overseas: number;
  maxOverseas: number;
  overseasLeft: number;
  minReserve: number;
  maxAffordableBid: number;
  safetyPct: number;
  roleCounts: { BAT: number; BOWL: number; AR: number; WK: number };
  warnings: string[];
}

export function computeSquadNeeds(
  team: TeamView,
  rules: RoomRulesView,
  overrideSquad?: SquadPlayerView[]
): SquadNeedsSummary {
  const squad = overrideSquad ?? team.squad ?? [];
  const roleCounts = { BAT: 0, BOWL: 0, AR: 0, WK: 0 };
  let overseas = 0;
  for (const p of squad) {
    roleCounts[p.role]++;
    if (p.overseas) overseas++;
  }
  const total = squad.length || team.squadCount || 0;
  const osCount = overseas || team.overseasCount || 0;
  const slotsLeftToMin = Math.max(0, rules.minSquad - total - 1);
  const minReserve = Math.max(0, rules.minSquad - total) * rules.minBase;
  const reserveAfterOneBuy = slotsLeftToMin * rules.minBase;
  const maxAffordableBid =
    total >= rules.maxSquad ? 0 : Math.max(0, team.purse - reserveAfterOneBuy);
  const safetyPct =
    rules.purse > 0 ? Math.max(0, Math.min(100, (maxAffordableBid / rules.purse) * 100)) : 0;

  const warnings: string[] = [];
  if (squad.length > 0 || total === 0) {
    if (roleCounts.WK === 0) warnings.push("Missing wicketkeeper (0 WK)");
    else if (roleCounts.WK === 1) warnings.push("Only 1 keeper (2 recommended)");
    if (roleCounts.BOWL + roleCounts.AR < 5) warnings.push("Thin bowling attack (<5 BOWL/AR)");
    if (roleCounts.BAT + roleCounts.WK < 5) warnings.push("Thin batting core (<5 BAT/WK)");
    const deathBowlingCount = squad.filter(
      (p) => (p.role === "BOWL" || p.role === "AR") && (p.stats?.economy ?? (p as { economy?: number }).economy ?? 99) <= 9.2
    ).length;
    if (squad.length >= 6 && deathBowlingCount < 2) {
      warnings.push("Thin economical/death bowling (<2 under 9.2 eco)");
    }
  }
  if (osCount >= rules.maxOverseas) warnings.push("Overseas slots full");
  if (total < rules.minSquad) warnings.push(`Need ${rules.minSquad - total} more for min squad`);

  return {
    total,
    minSquad: rules.minSquad,
    maxSquad: rules.maxSquad,
    overseas: osCount,
    maxOverseas: rules.maxOverseas,
    overseasLeft: Math.max(0, rules.maxOverseas - osCount),
    minReserve,
    maxAffordableBid,
    safetyPct,
    roleCounts,
    warnings,
  };
}

export function buildSquadsCsv(teams: TeamView[], roomCode: string): string {
  const header = [
    "room_code",
    "team_id",
    "owner_name",
    "player_name",
    "role",
    "nationality",
    "overseas",
    "retained",
    "price_lakhs",
    "price_display",
    "rating",
  ];
  const rows: string[] = [header.join(",")];
  for (const t of teams) {
    for (const p of t.squad ?? []) {
      rows.push(
        [
          roomCode,
          t.id,
          t.ownerName || (t.taken ? "Player" : "Unclaimed"),
          p.name,
          p.role,
          p.nationality || (p.overseas ? "Overseas" : "India"),
          p.overseas ? "true" : "false",
          p.isRetained ? "true" : "false",
          p.price,
          formatMoney(p.price),
          p.rating ?? "",
        ]
          .map(escapeCsvCell)
          .join(",")
      );
    }
  }
  return rows.join("\n");
}

export function downloadTextFile(filename: string, content: string, mime = "text/csv;charset=utf-8"): void {
  const blob = new Blob([content], { type: mime });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  document.body.removeChild(a);
  window.setTimeout(() => URL.revokeObjectURL(url), 1000);
}

/**
 * Generates a crisp shareable PNG result card via HTML Canvas (zero external libraries).
 */
export async function generateResultsCardPng(options: {
  roomName: string;
  code: string;
  modeLabel: string;
  ranked: ResultRow[];
}): Promise<Blob | null> {
  if (typeof document === "undefined") return null;
  const width = 1080;
  const rowCount = Math.min(10, Math.max(1, options.ranked.length));
  const height = 340 + rowCount * 62;
  const canvas = document.createElement("canvas");
  canvas.width = width;
  canvas.height = height;
  const ctx = canvas.getContext("2d");
  if (!ctx) return null;

  // Background
  ctx.fillStyle = "#0B0D12";
  ctx.fillRect(0, 0, width, height);

  // Top accent bar
  ctx.fillStyle = "#FF6B1A";
  ctx.fillRect(0, 0, width, 10);

  // Header
  ctx.fillStyle = "#FF6B1A";
  ctx.font = "700 22px system-ui, sans-serif";
  ctx.fillText(`AUCTION ARENA  ·  ROOM ${options.code}  ·  ${options.modeLabel.toUpperCase()}`, 56, 68);

  ctx.fillStyle = "#F1F5FF";
  ctx.font = "900 54px system-ui, sans-serif";
  ctx.fillText(options.roomName.toUpperCase().slice(0, 28), 56, 134);

  const winner = options.ranked[0];
  if (winner) {
    ctx.fillStyle = "#151923";
    ctx.fillRect(56, 168, width - 112, 92);
    ctx.fillStyle = "#FFC94D";
    ctx.fillRect(56, 168, 8, 92);
    ctx.font = "700 18px system-ui, sans-serif";
    ctx.fillText("WINNER", 88, 202);
    ctx.font = "900 38px system-ui, sans-serif";
    ctx.fillStyle = "#F1F5FF";
    ctx.fillText(`${winner.id}${winner.ownerName ? ` (${winner.ownerName})` : ""}`, 88, 242);
    ctx.fillStyle = "#FFC94D";
    ctx.textAlign = "right";
    ctx.fillText(`${winner.score} PTS`, width - 84, 232);
    ctx.textAlign = "left";
  }

  // Ranking rows
  let y = 304;
  ctx.font = "700 16px system-ui, sans-serif";
  ctx.fillStyle = "#9BA3B4";
  ctx.fillText("RK", 68, y);
  ctx.fillText("TEAM", 124, y);
  ctx.fillText("SCORE", 480, y);
  ctx.fillText("SQUAD", 680, y);
  ctx.textAlign = "right";
  ctx.fillText("PURSE LEFT", width - 68, y);
  ctx.textAlign = "left";
  y += 18;

  for (let i = 0; i < rowCount; i++) {
    const r = options.ranked[i];
    ctx.fillStyle = i === 0 ? "rgba(255,201,77,0.12)" : i % 2 === 0 ? "#151923" : "#10131B";
    ctx.fillRect(56, y, width - 112, 54);
    ctx.fillStyle = i === 0 ? "#FFC94D" : "#9BA3B4";
    ctx.font = "800 22px system-ui, sans-serif";
    ctx.fillText(`#${i + 1}`, 68, y + 35);
    ctx.fillStyle = "#F1F5FF";
    ctx.font = "700 22px system-ui, sans-serif";
    const nameLabel = `${r.id}${r.ownerName ? ` · ${r.ownerName}` : ""}`.slice(0, 22);
    ctx.fillText(nameLabel, 124, y + 35);
    ctx.fillStyle = i === 0 ? "#FFC94D" : "#FF6B1A";
    ctx.fillText(`${r.score}`, 480, y + 35);
    ctx.fillStyle = "#F1F5FF";
    ctx.fillText(`${r.squadCount ?? 0}`, 680, y + 35);
    ctx.textAlign = "right";
    ctx.fillStyle = i === 0 ? "#FFC94D" : "#F1F5FF";
    ctx.fillText(formatMoney(r.purse), width - 68, y + 35);
    ctx.textAlign = "left";
    y += 60;
  }

  // Footer disclaimer
  ctx.fillStyle = "#6E778B";
  ctx.font = "500 15px system-ui, sans-serif";
  ctx.fillText("Fan project — not affiliated with or endorsed by IPL/BCCI. Stats: Cricsheet (ODC-By).", 56, height - 22);

  return new Promise((resolve) => canvas.toBlob((blob) => resolve(blob), "image/png"));
}
