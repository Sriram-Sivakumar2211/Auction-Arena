import { escapeCsvCell, formatMoney } from "./format";
import type { ResultRow, RoomRulesView, SquadPlayerView, TeamView } from "./types";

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
  ctx.fillStyle = "#0A1330";
  ctx.fillRect(0, 0, width, height);

  // Top cyan bar
  ctx.fillStyle = "#22D3EE";
  ctx.fillRect(0, 0, width, 10);

  // Header
  ctx.fillStyle = "#22D3EE";
  ctx.font = "700 22px system-ui, sans-serif";
  ctx.fillText(`AUCTION ARENA  ·  ROOM ${options.code}  ·  ${options.modeLabel.toUpperCase()}`, 56, 68);

  ctx.fillStyle = "#F1F5FF";
  ctx.font = "900 54px system-ui, sans-serif";
  ctx.fillText(options.roomName.toUpperCase().slice(0, 28), 56, 134);

  const winner = options.ranked[0];
  if (winner) {
    ctx.fillStyle = "#132150";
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
  ctx.fillStyle = "#9FB0DA";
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
    ctx.fillStyle = i === 0 ? "rgba(255,201,77,0.12)" : i % 2 === 0 ? "#101D46" : "#0D183D";
    ctx.fillRect(56, y, width - 112, 54);
    ctx.fillStyle = i === 0 ? "#FFC94D" : "#9FB0DA";
    ctx.font = "800 22px system-ui, sans-serif";
    ctx.fillText(`#${i + 1}`, 68, y + 35);
    ctx.fillStyle = "#F1F5FF";
    ctx.font = "700 22px system-ui, sans-serif";
    const nameLabel = `${r.id}${r.ownerName ? ` · ${r.ownerName}` : ""}`.slice(0, 22);
    ctx.fillText(nameLabel, 124, y + 35);
    ctx.fillStyle = i === 0 ? "#FFC94D" : "#22D3EE";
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
  ctx.fillStyle = "#7D91C4";
  ctx.font = "500 15px system-ui, sans-serif";
  ctx.fillText("Fan project — not affiliated with or endorsed by IPL/BCCI. Stats: Cricsheet (ODC-By).", 56, height - 22);

  return new Promise((resolve) => canvas.toBlob((blob) => resolve(blob), "image/png"));
}
