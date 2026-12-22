"use client";

import React, { useMemo, useState } from "react";
import { formatMoney } from "@/lib/format";
import type { PlayerSetView, SaleLogEntry, TeamView } from "@/lib/types";

interface SetsLogPanelProps {
  lot: number;
  currentSet?: PlayerSetView | null;
  playerSets: PlayerSetView[];
  salesLog: SaleLogEntry[];
  teams: TeamView[];
}

export const SetsLogPanel = React.memo(function SetsLogPanel({
  lot,
  currentSet,
  playerSets,
  salesLog,
  teams,
}: SetsLogPanelProps) {
  const [setFilter, setSetFilter] = useState("ALL");
  const [salesFilter, setSalesFilter] = useState("ALL");

  const upcomingSets = useMemo(() => {
    const after = playerSets.filter((s) => s.startIndex + s.count > lot);
    return setFilter === "ALL" ? after : after.filter((s) => s.role === setFilter);
  }, [playerSets, lot, setFilter]);

  const filteredSales = useMemo(
    () => (salesFilter === "ALL" ? salesLog : salesLog.filter((s) => s.teamId === salesFilter)),
    [salesLog, salesFilter]
  );

  return (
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
            className={`set-chip ${currentSet?.name === s.name ? "is-current" : ""}`}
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
          {teams.map((t) => (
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
          filteredSales.slice(0, 20).map((sl) => (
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
  );
});
