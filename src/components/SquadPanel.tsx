"use client";

import React, { useMemo, useState } from "react";
import { formatMoney } from "@/lib/format";
import { computeSquadNeeds } from "@/lib/analytics";
import { TeamBadge } from "./TeamBadge";
import type { RoomRulesView, SquadPlayerView, TeamView } from "@/lib/types";

interface SquadPanelProps {
  mineTeam: TeamView | null;
  mySquad: SquadPlayerView[];
  loadingSquad: boolean;
  rules: RoomRulesView;
}

export const SquadPanel = React.memo(function SquadPanel({
  mineTeam,
  mySquad,
  loadingSquad,
  rules,
}: SquadPanelProps) {
  const [visibleLimit, setVisibleLimit] = useState(25);

  const squadNeeds = useMemo(
    () => (mineTeam ? computeSquadNeeds(mineTeam, rules, mySquad) : null),
    [mineTeam, rules, mySquad]
  );

  if (!mineTeam || !squadNeeds) {
    return <p className="empty-note">Spectating or no franchise picked.</p>;
  }

  const visibleSquad = mySquad.slice(0, visibleLimit);

  return (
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
      {loadingSquad && mySquad.length === 0 ? (
        <div className="sets-panel">
          <div className="skeleton-line short" />
          <div className="skeleton-line" />
        </div>
      ) : (
        <>
          <ul className="squad-list">
            {visibleSquad.map((x) => (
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
          {mySquad.length > visibleLimit && (
            <div style={{ padding: "8px 14px" }}>
              <button
                type="button"
                className="btn-ghost btn-sm"
                onClick={() => setVisibleLimit((v) => v + 25)}
              >
                Show more ({mySquad.length - visibleLimit} left)
              </button>
            </div>
          )}
        </>
      )}
    </>
  );
});
