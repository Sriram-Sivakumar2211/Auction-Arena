"use client";

import React from "react";

export const TEAM_COLORS: Record<string, { bg: string; ink: string }> = {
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

export function teamColor(id: string): { bg: string; ink: string } {
  return TEAM_COLORS[id] ?? { bg: "#334155", ink: "#F1F5FF" };
}

export const TeamBadge = React.memo(function TeamBadge({
  id,
  size,
}: {
  id: string;
  size?: "sm" | "lg";
}) {
  const c = teamColor(id);
  const cls = size === "sm" ? "badge badge-sm" : size === "lg" ? "badge badge-lg" : "badge";
  return (
    <span className={cls} style={{ backgroundColor: c.bg, color: c.ink }}>
      {id}
    </span>
  );
});
