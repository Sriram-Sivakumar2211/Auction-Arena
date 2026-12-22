"use client";

import React, { useEffect, useState } from "react";
import { getTeamSquad } from "@/lib/auction-api";
import { formatMoney } from "@/lib/format";
import type { RoomRulesView, SquadPlayerView, TeamView } from "@/lib/types";
import { TeamBadge } from "./TeamBadge";
import { CountryPill, RoleIcon } from "./RoleIcon";

interface TeamSquadModalProps {
  roomCode: string;
  team: TeamView;
  rules: RoomRulesView;
  onClose: () => void;
}

export const TeamSquadModal = React.memo(function TeamSquadModal({
  roomCode,
  team,
  rules,
  onClose,
}: TeamSquadModalProps) {
  const [squad, setSquad] = useState<SquadPlayerView[]>(team.squad ?? []);
  const [loading, setLoading] = useState(true);
  const [err, setErr] = useState("");

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setErr("");
    void getTeamSquad(roomCode, team.id, 0, 100)
      .then((res) => {
        if (!cancelled) setSquad(res.squad);
      })
      .catch((e) => {
        if (!cancelled) setErr(e instanceof Error ? e.message : "Could not load squad.");
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [roomCode, team.id]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);

  const roleCounts = { BAT: 0, BOWL: 0, AR: 0, WK: 0 };
  let osCount = 0;
  for (const p of squad) {
    roleCounts[p.role]++;
    if (p.overseas) osCount++;
  }

  return (
    <div className="modal-backdrop" role="dialog" aria-modal="true" aria-label={`${team.id} squad`} onClick={onClose}>
      <div className="modal-panel" onClick={(e) => e.stopPropagation()}>
        <div className="modal-head">
          <div className="entry-opts">
            <TeamBadge id={team.id} size="lg" />
            <div>
              <div className="kicker">
                {team.ownerName ? team.ownerName : "Unclaimed"}
              </div>
              <div className="squad-purse num">{formatMoney(team.purse)}</div>
            </div>
          </div>
          <button type="button" className="btn-ghost btn-sm" onClick={onClose} aria-label="Close squad modal">
            Close
          </button>
        </div>

        <div className="role-counts" style={{ padding: "8px 16px", borderBottom: "1px solid var(--line)" }}>
          <div className="role-count-cell"><strong className="num">{squad.length}/{rules.maxSquad}</strong>TOTAL</div>
          <div className="role-count-cell"><strong className="num">{osCount}/{rules.maxOverseas}</strong>OS</div>
          <div className="role-count-cell"><strong className="num">{roleCounts.BAT}/{roleCounts.WK}</strong>BAT/WK</div>
          <div className="role-count-cell"><strong className="num">{roleCounts.AR}/{roleCounts.BOWL}</strong>AR/BOWL</div>
        </div>

        <div className="modal-body">
          {err && <div className="warn-inline">{err}</div>}
          {loading && squad.length === 0 ? (
            <div style={{ padding: 14 }}>
              <div className="skeleton-line short" />
              <div className="skeleton-line" />
            </div>
          ) : squad.length === 0 ? (
            <p className="empty-note">No players in this squad yet.</p>
          ) : (
            <ul className="squad-list" style={{ maxHeight: "none" }}>
              {squad.map((p) => (
                <li key={p.id} className="squad-item">
                  <div>
                    <div className="squad-item-name entry-opts" style={{ gap: 6 }}>
                      <RoleIcon role={p.role} />
                      <span>{p.name}</span>
                      <CountryPill nationality={p.nationality} overseas={p.overseas} />
                    </div>
                    <div className="squad-item-meta">
                      {p.role}
                      {p.rating !== null ? ` · Rating ${p.rating}` : ""}
                      {p.isRetained ? " · Retained" : ""}
                    </div>
                  </div>
                  <div className="squad-item-price num">{formatMoney(p.price)}</div>
                </li>
              ))}
            </ul>
          )}
        </div>
      </div>
    </div>
  );
});
