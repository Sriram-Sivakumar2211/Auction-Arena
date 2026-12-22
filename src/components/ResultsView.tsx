"use client";

import React, { useMemo, useState } from "react";
import { formatMoney } from "@/lib/format";
import {
  buildSquadsCsv,
  computeBestPlayingXI,
  downloadTextFile,
  generateResultsCardPng,
} from "@/lib/analytics";
import type { AwardEntry, ResultRow, RoomRulesView, SaleLogEntry, TeamView } from "@/lib/types";
import { CountryPill, RoleIcon } from "./RoleIcon";

const TEAM_COLORS: Record<string, { bg: string; ink: string }> = {
  CSK: { bg: "#EAB308", ink: "#0B0D12" },
  DC: { bg: "#2563EB", ink: "#F1F5FF" },
  GT: { bg: "#0F766E", ink: "#F1F5FF" },
  KKR: { bg: "#7E22CE", ink: "#F1F5FF" },
  LSG: { bg: "#0369A1", ink: "#F1F5FF" },
  MI: { bg: "#1D4ED8", ink: "#F1F5FF" },
  PBKS: { bg: "#9F1239", ink: "#F1F5FF" },
  RCB: { bg: "#B91C1C", ink: "#F1F5FF" },
  RR: { bg: "#BE185D", ink: "#F1F5FF" },
  SRH: { bg: "#F97316", ink: "#0B0D12" },
};

function Badge({ id, size }: { id: string; size?: "sm" | "lg" }) {
  const c = TEAM_COLORS[id] ?? { bg: "#334155", ink: "#F1F5FF" };
  const cls = size === "sm" ? "badge badge-sm" : size === "lg" ? "badge badge-lg" : "badge";
  return (
    <span className={cls} style={{ backgroundColor: c.bg, color: c.ink }}>
      {id}
    </span>
  );
}

interface ResultsViewProps {
  code: string;
  roomName: string;
  modeLabel: string;
  rules?: RoomRulesView;
  results: ResultRow[];
  unclaimedResults?: ResultRow[];
  awards?: AwardEntry[];
  teams: TeamView[];
  salesLog?: SaleLogEntry[];
  mineTeamId?: string | null;
  isHost?: boolean;
  unsoldCount?: number;
  rematchCode?: string | null;
  onStartAccelerated?: () => void;
  onRematch?: () => void;
  onJoinRematch?: (code: string) => void;
  onNewRoom?: () => void;
  onHome?: () => void;
  busy?: boolean;
}

export function ResultsView({
  code,
  roomName,
  modeLabel,
  results,
  unclaimedResults = [],
  awards = [],
  teams,
  salesLog = [],
  mineTeamId,
  isHost,
  unsoldCount = 0,
  rematchCode,
  onStartAccelerated,
  onRematch,
  onJoinRematch,
  onNewRoom,
  onHome,
  busy,
}: ResultsViewProps) {
  const [copiedLink, setCopiedLink] = useState(false);
  const [sharingCard, setSharingCard] = useState(false);
  const [salesFilter, setSalesFilter] = useState<string>("ALL");
  const [xiTeamId, setXiTeamId] = useState<string>(mineTeamId || results[0]?.id || teams[0]?.id || "");

  const maxScore = Math.max(100, ...results.map((r) => Number(r.score) || 0));
  const mineTeam = teams.find((t) => t.id === mineTeamId) ?? null;
  const xiTeam = teams.find((t) => t.id === (xiTeamId || mineTeamId || results[0]?.id)) ?? mineTeam ?? teams[0] ?? null;
  const bestXI = useMemo(
    () => (xiTeam && (xiTeam.squad?.length ?? 0) > 0 ? computeBestPlayingXI(xiTeam.squad ?? [], 4) : null),
    [xiTeam]
  );
  const filteredSales =
    salesFilter === "ALL" ? salesLog : salesLog.filter((s) => s.teamId === salesFilter);

  const handleCopyResultsLink = async () => {
    const url = `${window.location.origin}/results/${encodeURIComponent(code)}`;
    try {
      await navigator.clipboard.writeText(url);
      setCopiedLink(true);
      window.setTimeout(() => setCopiedLink(false), 1800);
    } catch {
      window.prompt("Copy results link:", url);
    }
  };

  const handleShareImage = async () => {
    setSharingCard(true);
    try {
      const blob = await generateResultsCardPng({
        roomName,
        code,
        modeLabel,
        ranked: results,
      });
      if (!blob) return;
      const file = new File([blob], `auction-arena-${code}.png`, { type: "image/png" });
      if (navigator.canShare && navigator.canShare({ files: [file] })) {
        await navigator.share({
          files: [file],
          title: `${roomName} — Auction Arena Results`,
        });
      } else {
        const url = URL.createObjectURL(blob);
        const a = document.createElement("a");
        a.href = url;
        a.download = `auction-arena-${code}.png`;
        document.body.appendChild(a);
        a.click();
        document.body.removeChild(a);
        window.setTimeout(() => URL.revokeObjectURL(url), 1000);
      }
    } finally {
      setSharingCard(false);
    }
  };

  const handleDownloadCsv = () => {
    const csv = buildSquadsCsv(teams, code);
    downloadTextFile(`auction-arena-${code}-squads.csv`, csv);
  };

  return (
    <section className="results">
      <div className="results-head">
        <div>
          <span className="kicker">
            Room {code} · {modeLabel} · Auction complete
          </span>
          <h1>{roomName}</h1>
        </div>
        <div className="results-actions">
          <button type="button" onClick={() => void handleCopyResultsLink()}>
            {copiedLink ? "Link copied" : "Share link"}
          </button>
          <button
            type="button"
            onClick={() => void handleShareImage()}
            disabled={sharingCard || results.length === 0}
          >
            {sharingCard ? "Rendering..." : "Share card"}
          </button>
          <button type="button" onClick={handleDownloadCsv}>
            Export CSV
          </button>
          {isHost && unsoldCount > 0 && onStartAccelerated && (
            <button type="button" onClick={onStartAccelerated} disabled={busy}>
              Re-auction unsold ({unsoldCount})
            </button>
          )}
          {rematchCode && onJoinRematch && (
            <button
              type="button"
              className="btn-primary"
              onClick={() => onJoinRematch(rematchCode)}
            >
              Join rematch ({rematchCode})
            </button>
          )}
          {!rematchCode && isHost && onRematch && (
            <button type="button" className="btn-primary" onClick={onRematch} disabled={busy}>
              Rematch
            </button>
          )}
          {onNewRoom && (
            <button type="button" className="btn-ghost" onClick={onNewRoom} disabled={busy}>
              New room
            </button>
          )}
          {onHome && (
            <button type="button" className="btn-ghost" onClick={onHome}>
              Home
            </button>
          )}
        </div>
      </div>

      {results.length > 0 && (
        <div className="podium">
          {results.slice(0, 3).map((r, i) => {
            const podClass = i === 0 ? "is-first" : i === 1 ? "is-second" : "is-third";
            const c = TEAM_COLORS[r.id] ?? { bg: "#334155", ink: "#F1F5FF" };
            return (
              <article
                key={r.id}
                className={`pod-step ${podClass}`}
                style={i === 0 ? undefined : { borderTopColor: c.bg }}
              >
                <div className="pod-rank-row">
                  <span className="pod-rank num">#{i + 1}</span>
                  {i === 0 && <span className="pod-winner-tag">Winner</span>}
                </div>
                <div className="entry-opts">
                  <Badge id={r.id} size="lg" />
                  {r.ownerName && <span className="owner-label">{r.ownerName}</span>}
                </div>
                <div>
                  <div className="kicker">Total score</div>
                  <div className="pod-score num">{r.score}</div>
                </div>
                {r.underMinSquad && (
                  <div className="warn-inline" role="alert">
                    {r.minSquadWarning || "Under minimum squad"}
                  </div>
                )}
                <div className="pod-metrics num">
                  <span>
                    BAT <strong>{r.batting}</strong>
                  </span>
                  <span>
                    BOWL <strong>{r.bowling}</strong>
                  </span>
                  <span>
                    FORM <strong>{r.recentForm ?? "-"}</strong>
                  </span>
                  <span>
                    BAL <strong>{r.balance}</strong>
                  </span>
                  <span>
                    DEP <strong>{r.depth}</strong>
                  </span>
                  <span>
                    VAL <strong>{r.value ?? "-"}</strong>
                  </span>
                </div>
                <div className="kicker num">
                  Conf: {r.confidence ?? 100}% · Purse left: {formatMoney(r.purse)}
                </div>
              </article>
            );
          })}
        </div>
      )}

      {awards.length > 0 && (
        <>
          <h2 className="ranking-title">Awards (Claimed Teams)</h2>
          <div className="awards-grid">
            {awards.map((a) => (
              <article key={a.key} className="award-cell">
                <div className="award-head">
                  <span className="kicker">{a.title}</span>
                  {a.teamId ? <Badge id={a.teamId} size="sm" /> : <span className="kicker">N/A</span>}
                </div>
                <div className="award-detail">{a.detail}</div>
              </article>
            ))}
          </div>
        </>
      )}

      <h2 className="ranking-title">Player Leaderboard</h2>
      <div className="rank-list" role="table" aria-label="Claimed franchise leaderboard">
        <div className="rank-row is-head" role="row">
          <div>Rk</div>
          <div>Team</div>
          <div>Score</div>
          <div className="col-hide-sm" style={{ textAlign: "right" }}>Bat</div>
          <div className="col-hide-sm" style={{ textAlign: "right" }}>Bowl</div>
          <div className="col-hide-sm" style={{ textAlign: "right" }}>Form</div>
          <div className="col-hide-sm" style={{ textAlign: "right" }}>Bal</div>
          <div className="col-hide-sm" style={{ textAlign: "right" }}>Dep</div>
          <div className="col-hide-sm" style={{ textAlign: "right" }}>Val</div>
          <div className="col-hide-sm" style={{ textAlign: "right" }}>Conf</div>
          <div style={{ textAlign: "right" }}>Purse</div>
        </div>
        {results.map((r, i) => {
          const pct = Math.max(0, Math.min(100, (Number(r.score) / maxScore) * 100));
          return (
            <div key={r.id} className={`rank-row ${i === 0 ? "is-winner" : ""}`}>
              <div className="rank-pos num">{i + 1}</div>
              <div className="rank-team-cell">
                <Badge id={r.id} size="sm" />
                {r.ownerName && <span className="owner-label-sm">{r.ownerName}</span>}
              </div>
              <div className="rank-score-cell">
                <div className="rank-score-top">
                  <span className="rank-score-num num">{r.score}</span>
                  <span className="kicker num">{r.squadCount ?? 0} players</span>
                </div>
                <div className="bar-track" aria-hidden="true">
                  <div className="bar-fill" style={{ width: `${pct.toFixed(1)}%` }} />
                </div>
              </div>
              <div className="rank-sub num col-hide-sm">{r.batting}</div>
              <div className="rank-sub num col-hide-sm">{r.bowling}</div>
              <div className="rank-sub num col-hide-sm">{r.recentForm ?? "-"}</div>
              <div className="rank-sub num col-hide-sm">{r.balance}</div>
              <div className="rank-sub num col-hide-sm">{r.depth}</div>
              <div className="rank-sub num col-hide-sm">{r.value ?? "-"}</div>
              <div className="rank-sub num col-hide-sm">{r.confidence ?? 100}%</div>
              <div className="rank-purse num">{formatMoney(r.purse)}</div>
              {r.underMinSquad && (
                <div className="warn-inline rank-explain" role="alert">
                  {r.minSquadWarning || "Under minimum squad size"}
                </div>
              )}
              {r.explanation && r.explanation.length > 0 && (
                <div className="rank-explain">{r.explanation.join(" · ")}</div>
              )}
            </div>
          );
        })}
      </div>

      {unclaimedResults.length > 0 && (
        <>
          <h2 className="ranking-title">Unclaimed Teams (Excluded from Awards &amp; Leaderboard)</h2>
          <div className="rank-list">
            {unclaimedResults.map((r) => (
              <div key={r.id} className="rank-row is-unclaimed">
                <div className="rank-pos num">—</div>
                <div className="rank-team-cell">
                  <Badge id={r.id} size="sm" />
                  <span className="kicker">Unclaimed</span>
                </div>
                <div className="rank-score-cell">
                  <span className="rank-score-num num">{r.score}</span>
                  <span className="kicker num">{r.squadCount ?? 0} players</span>
                </div>
                <div className="rank-sub num col-hide-sm">{r.batting}</div>
                <div className="rank-sub num col-hide-sm">{r.bowling}</div>
                <div className="rank-sub num col-hide-sm">{r.recentForm ?? "-"}</div>
                <div className="rank-sub num col-hide-sm">{r.balance}</div>
                <div className="rank-sub num col-hide-sm">{r.depth}</div>
                <div className="rank-sub num col-hide-sm">{r.value ?? "-"}</div>
                <div className="rank-sub num col-hide-sm">{r.confidence ?? 100}%</div>
                <div className="rank-purse num">{formatMoney(r.purse)}</div>
              </div>
            ))}
          </div>
        </>
      )}

      {salesLog.length > 0 && (
        <div className="results-squad">
          <div className="lobbies-head">
            <h2>Auction Sales Log</h2>
            <select
              aria-label="Filter sales by team"
              value={salesFilter}
              onChange={(e) => setSalesFilter(e.target.value)}
              style={{ minHeight: 44 }}
            >
              <option value="ALL">All teams ({salesLog.length})</option>
              {teams.map((t) => (
                <option key={t.id} value={t.id}>
                  {t.id}
                </option>
              ))}
            </select>
          </div>
          <ul className="results-squad-grid">
            {filteredSales.map((s) => (
              <li key={`${s.playerId}-${s.teamId}`}>
                <div>
                  <div className="squad-item-name">{s.playerName}</div>
                  <div className="squad-item-meta">
                    {s.teamId} · {s.role} · {s.overseas ? "OS" : "IND"}
                  </div>
                </div>
                <span className="squad-item-price num">{formatMoney(s.price)}</span>
              </li>
            ))}
          </ul>
        </div>
      )}

      {teams.some((t) => (t.squad?.length ?? 0) > 0) && (
        <div className="results-squad">
          <div className="lobbies-head">
            <h2>Best Playing XI (Max 4 OS)</h2>
            <select
              aria-label="Select team for Best Playing XI"
              value={xiTeam?.id || ""}
              onChange={(e) => setXiTeamId(e.target.value)}
              style={{ minHeight: 44 }}
            >
              {teams.map((t) => (
                <option key={t.id} value={t.id}>
                  {t.id}
                  {t.ownerName ? ` (${t.ownerName})` : ""}
                </option>
              ))}
            </select>
          </div>
          {bestXI && (
            <>
              <p className="kicker num" style={{ marginTop: 6 }}>
                Avg index: {bestXI.avgScore} · {bestXI.roleCounts.BAT} BAT / {bestXI.roleCounts.WK} WK /{" "}
                {bestXI.roleCounts.AR} AR / {bestXI.roleCounts.BOWL} BOWL · {bestXI.overseasCount} OS
              </p>
              <ul className="results-squad-grid">
                {bestXI.players.map((x, idx) => (
                  <li key={x.id}>
                    <div>
                      <div className="squad-item-name entry-opts" style={{ gap: 6 }}>
                        <span className="kicker num">#{idx + 1}</span>
                        <RoleIcon role={x.role} />
                        <span>{x.name}</span>
                        <CountryPill nationality={x.nationality} overseas={x.overseas} />
                      </div>
                      <div className="squad-item-meta">
                        {x.role} · Rating {x.rating ?? "N/A"}
                      </div>
                    </div>
                    <span className="squad-item-price num">{formatMoney(x.price)}</span>
                  </li>
                ))}
              </ul>
            </>
          )}
        </div>
      )}

      {mineTeam && (mineTeam.squad?.length ?? 0) > 0 && (
        <div className="results-squad">
          <h2>
            Your squad ({mineTeam.id} · {mineTeam.squad?.length ?? 0} players)
          </h2>
          <ul className="results-squad-grid">
            {(mineTeam.squad ?? []).map((x) => (
              <li key={x.id}>
                <div>
                  <div className="squad-item-name">{x.name}</div>
                  <div className="squad-item-meta">
                    {x.role} · {x.overseas ? "OS" : "IND"}
                    {x.isRetained ? " · Retained" : ""}
                  </div>
                </div>
                <span className="squad-item-price num">{formatMoney(x.price)}</span>
              </li>
            ))}
          </ul>
        </div>
      )}

      <p className="disclaimer">
        Fan project — not affiliated with, endorsed by, or connected to the IPL or BCCI. Player
        match statistics derived from Cricsheet (ODC-By).
      </p>
    </section>
  );
}
