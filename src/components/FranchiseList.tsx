"use client";

import React from "react";
import { formatMoney } from "@/lib/format";
import { TeamBadge, teamColor } from "./TeamBadge";
import type { TeamView } from "@/lib/types";

interface FranchiseListProps {
  teams: TeamView[];
  takenCount: number;
  maxSquad: number;
  leader: string | null;
  hostId?: string;
  myUserId: string | null;
  isHost: boolean;
  optedOutTeams: string[];
  onKick: (userId: string, name: string) => void;
  onInspectTeam: (team: TeamView) => void;
}

export const FranchiseList = React.memo(function FranchiseList({
  teams,
  takenCount,
  maxSquad,
  leader,
  hostId,
  myUserId,
  isHost,
  optedOutTeams,
  onKick,
  onInspectTeam,
}: FranchiseListProps) {
  const optedOutSet = React.useMemo(() => new Set(optedOutTeams), [optedOutTeams]);

  return (
    <aside className="col col-teams" aria-label="Franchise purses">
      <div className="col-head">
        <h2>Teams</h2>
        <span className="kicker">{takenCount} active · tap to view</span>
      </div>
      <ul className="team-list">
        {teams.map((t) => {
          const c = teamColor(t.id);
          const isLead = t.id === leader;
          const isOut = optedOutSet.has(t.id);
          const count = t.squadCount ?? t.squad?.length ?? 0;
          const osCount =
            t.overseasCount ?? (t.squad ? t.squad.filter((x) => x.overseas).length : 0);

          return (
            <li
              key={t.id}
              className={`team-row ${isLead ? "is-leader" : ""} ${t.isMine ? "is-mine" : ""} ${isOut ? "is-out" : ""}`}
              style={{ borderLeftColor: c.bg }}
            >
              <button
                type="button"
                className="team-row-btn"
                onClick={() => onInspectTeam(t)}
                aria-label={`View ${t.id} squad (${count} players, ${formatMoney(t.purse)} left)`}
              >
                <div className="team-row-left">
                  <TeamBadge id={t.id} size="sm" />
                  <div className="team-row-meta">
                    <div className="team-row-tags">
                      {isLead && <span className="tag-lead">Lead</span>}
                      {isOut && <span className="tag-out">Out</span>}
                      {t.ownerId && t.ownerId === hostId && <span className="tag-host">Host</span>}
                      {t.ownerName && <span>{t.ownerName}</span>}
                      {!t.taken && <span>Unclaimed</span>}
                    </div>
                    <div className="team-row-counts num">
                      {count}/{maxSquad} · {osCount} OS
                    </div>
                  </div>
                </div>
                <div className="team-row-purse num">{formatMoney(t.purse)}</div>
              </button>
              {isHost && t.taken && t.ownerId && t.ownerId !== myUserId && (
                <button
                  type="button"
                  className="btn-danger btn-sm team-kick-btn"
                  onClick={() => onKick(t.ownerId!, t.ownerName || t.id)}
                  aria-label={`Kick ${t.ownerName || t.id}`}
                >
                  Kick
                </button>
              )}
            </li>
          );
        })}
      </ul>
    </aside>
  );
});
