"use client";

import React, { useEffect, useState } from "react";
import { searchPlayers } from "@/lib/auction-api";
import { formatMoney } from "@/lib/format";
import type { AuctionMode, PlayerView } from "@/lib/types";
import { CountryPill, RoleIcon } from "./RoleIcon";

interface PlayerSearchDrawerProps {
  mode: AuctionMode;
  shortlist: number[];
  onToggleStar: (playerId: number) => void;
  onClose: () => void;
}

export const PlayerSearchDrawer = React.memo(function PlayerSearchDrawer({
  mode,
  shortlist,
  onToggleStar,
  onClose,
}: PlayerSearchDrawerProps) {
  const [query, setQuery] = useState("");
  const [role, setRole] = useState("ALL");
  const [starredOnly, setStarredOnly] = useState(false);
  const [page, setPage] = useState(1);
  const [players, setPlayers] = useState<PlayerView[]>([]);
  const [total, setTotal] = useState(0);
  const [loading, setLoading] = useState(false);
  const [err, setErr] = useState("");

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);

  useEffect(() => {
    let cancelled = false;
    const t = window.setTimeout(() => {
      setLoading(true);
      setErr("");
      void searchPlayers({
        query,
        role,
        poolType: mode === "replay_2027" ? "replay_2027" : "mega_real",
        page,
        pageSize: 20,
      })
        .then((res) => {
          if (cancelled) return;
          setPlayers(res.players);
          setTotal(res.total);
        })
        .catch((e) => {
          if (!cancelled) setErr(e instanceof Error ? e.message : "Could not load players.");
        })
        .finally(() => {
          if (!cancelled) setLoading(false);
        });
    }, 180);
    return () => {
      cancelled = true;
      window.clearTimeout(t);
    };
  }, [query, role, page, mode]);

  const shortlistSet = new Set(shortlist);
  const visible = starredOnly ? players.filter((p) => shortlistSet.has(p.id)) : players;

  return (
    <div className="modal-backdrop" role="dialog" aria-modal="true" aria-label="Player pool search and shortlist" onClick={onClose}>
      <div className="modal-panel modal-panel-lg" onClick={(e) => e.stopPropagation()}>
        <div className="modal-head">
          <div>
            <div className="kicker">
              {mode === "replay_2027" ? "IPL 2027 eligible pool" : "Mega real pool (1,017)"}
            </div>
            <h2 style={{ margin: 0, fontFamily: "var(--display)", fontSize: 26, textTransform: "uppercase" }}>
              Search &amp; Shortlist ({shortlist.length} starred)
            </h2>
          </div>
          <button type="button" className="btn-ghost btn-sm" onClick={onClose}>
            Close
          </button>
        </div>

        <div className="search-controls">
          <input
            type="text"
            placeholder="Search player name..."
            aria-label="Search player name"
            value={query}
            onChange={(e) => {
              setQuery(e.target.value);
              setPage(1);
            }}
          />
          <select
            aria-label="Filter role"
            value={role}
            onChange={(e) => {
              setRole(e.target.value);
              setPage(1);
            }}
          >
            <option value="ALL">All roles</option>
            <option value="BAT">BAT</option>
            <option value="WK">WK</option>
            <option value="AR">AR</option>
            <option value="BOWL">BOWL</option>
          </select>
          <button
            type="button"
            className={starredOnly ? "btn-primary btn-sm" : "btn-ghost btn-sm"}
            onClick={() => setStarredOnly((v) => !v)}
            aria-pressed={starredOnly}
          >
            Starred only
          </button>
        </div>

        <div className="modal-body">
          {err && <div className="warn-inline">{err}</div>}
          {loading && players.length === 0 ? (
            <div style={{ padding: 14 }}>
              <div className="skeleton-line short" />
              <div className="skeleton-line" />
            </div>
          ) : visible.length === 0 ? (
            <p className="empty-note">No matching players on this page.</p>
          ) : (
            <ul className="squad-list" style={{ maxHeight: "none" }}>
              {visible.map((p) => {
                const isStar = shortlistSet.has(p.id);
                return (
                  <li key={p.id} className="squad-item">
                    <div>
                      <div className={`squad-item-name entry-opts ${isStar ? "is-starred-txt" : ""}`} style={{ gap: 6 }}>
                        <RoleIcon role={p.role} />
                        <span>{p.name}</span>
                        <CountryPill nationality={p.nationality} overseas={p.overseas} />
                      </div>
                      <div className="squad-item-meta num">
                        {p.role} · Base {formatMoney(p.base)} · Rating {p.rating ?? "N/A"}
                      </div>
                    </div>
                    <button
                      type="button"
                      className={`btn-sm ${isStar ? "btn-primary" : "btn-ghost"}`}
                      onClick={() => onToggleStar(p.id)}
                      aria-pressed={isStar}
                    >
                      {isStar ? "Starred" : "Star"}
                    </button>
                  </li>
                );
              })}
            </ul>
          )}
        </div>

        <div className="modal-foot">
          <span className="kicker num">
            Page {page} · {total} matches
          </span>
          <div className="entry-opts">
            <button
              type="button"
              className="btn-ghost btn-sm"
              disabled={page <= 1 || loading}
              onClick={() => setPage((v) => Math.max(1, v - 1))}
            >
              Prev
            </button>
            <button
              type="button"
              className="btn-ghost btn-sm"
              disabled={page * 20 >= total || loading}
              onClick={() => setPage((v) => v + 1)}
            >
              Next
            </button>
          </div>
        </div>
      </div>
    </div>
  );
});
