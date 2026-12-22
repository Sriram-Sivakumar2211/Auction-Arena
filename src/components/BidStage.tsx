"use client";

import React, { useEffect, useRef, useState } from "react";
import { formatMoney } from "@/lib/format";
import type { SoundSettings } from "@/lib/sound";
import type { LotBidEntry, PlayerView, RoomRulesView, TeamView } from "@/lib/types";
import { TeamBadge, teamColor } from "./TeamBadge";
import { CountdownRing } from "./CountdownRing";
import { CountryPill, RoleIcon } from "./RoleIcon";

const JUMP_RAISES = [
  { label: "+₹50 L", add: 50 },
  { label: "+₹1 Cr", add: 100 },
  { label: "+₹2 Cr", add: 200 },
] as const;

interface BidStageProps {
  roomCode: string;
  lot: number;
  roundNumber: number;
  unsoldCount: number;
  player: PlayerView | null;
  upcomingPlayers: Array<{
    id: number;
    name: string;
    role: string;
    overseas: boolean;
    base: number;
    rating: number | null;
  }>;
  bid: number;
  next: number;
  leader: string | null;
  leaderName: string | null;
  lotEndsAt: string | null;
  isPaused: boolean;
  pausedRemainingMs: number | null;
  rules: RoomRulesView;
  mineTeam: TeamView | null;
  isHost: boolean;
  isSpectator: boolean;
  isMyTeamOptedOut: boolean;
  isLeaderMine: boolean;
  isBidPending: boolean;
  pendingAmount: number | null;
  actionBusy: boolean;
  timerExpired: boolean;
  maxAffordableBid: number;
  isStarred: boolean;
  shortlistIds: number[];
  stampText: string;
  floatingReactions: { id: number; symbol: string }[];
  lotBids: LotBidEntry[];
  clockOffsetRef: React.MutableRefObject<number>;
  soundRef: React.MutableRefObject<SoundSettings>;
  dockSubRef: React.RefObject<HTMLDivElement | null>;
  onToggleStar: (id: number) => void;
  onOpenSearch: () => void;
  onBid: () => void;
  onJumpBid: (amount: number) => void;
  onPass: () => void;
  onPauseToggle: () => void;
  onSkip: () => void;
  onStartAccelerated: () => void;
  onEndAuction: () => void;
  onExpiredStateChange: (expired: boolean) => void;
  onFinalize: (code: string, lotKey: string) => void;
}

export const BidStage = React.memo(function BidStage({
  roomCode,
  lot,
  roundNumber,
  unsoldCount,
  player,
  upcomingPlayers,
  bid,
  next,
  leader,
  leaderName,
  lotEndsAt,
  isPaused,
  pausedRemainingMs,
  rules,
  mineTeam,
  isHost,
  isSpectator,
  isMyTeamOptedOut,
  isLeaderMine,
  isBidPending,
  pendingAmount,
  actionBusy,
  timerExpired,
  maxAffordableBid,
  isStarred,
  shortlistIds,
  stampText,
  floatingReactions,
  lotBids,
  clockOffsetRef,
  soundRef,
  dockSubRef,
  onToggleStar,
  onOpenSearch,
  onBid,
  onJumpBid,
  onPass,
  onPauseToggle,
  onSkip,
  onStartAccelerated,
  onEndAuction,
  onExpiredStateChange,
  onFinalize,
}: BidStageProps) {
  const [confirmEnd, setConfirmEnd] = useState(false);
  const confirmTimerRef = useRef<number | null>(null);
  const bidPriceRef = useRef<HTMLDivElement | null>(null);
  const prevDisplayedBidRef = useRef<number>(bid);

  const displayedPrice =
    isBidPending && pendingAmount !== null ? pendingAmount : bid || player?.base || 0;
  const displayedLeader = isBidPending && mineTeam ? mineTeam.id : leader;
  const displayedLeaderName = isBidPending && mineTeam ? mineTeam.ownerName : leaderName;

  useEffect(() => {
    setConfirmEnd(false);
    if (confirmTimerRef.current) {
      window.clearTimeout(confirmTimerRef.current);
      confirmTimerRef.current = null;
    }
  }, [lot]);

  useEffect(() => {
    const cur = bid || 0;
    if (cur > prevDisplayedBidRef.current && bidPriceRef.current) {
      const reduced = window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
      if (!reduced && typeof bidPriceRef.current.animate === "function") {
        bidPriceRef.current.animate(
          [
            { transform: "scale(1)" },
            { transform: "scale(1.06)", filter: "brightness(1.2)" },
            { transform: "scale(1)" },
          ],
          { duration: 240, easing: "cubic-bezier(0.2, 0.9, 0.3, 1)" }
        );
      }
    }
    prevDisplayedBidRef.current = cur;
  }, [bid, lot]);

  const canBid =
    !isBidPending &&
    !actionBusy &&
    !isSpectator &&
    !!mineTeam &&
    !isPaused &&
    !isLeaderMine &&
    !isMyTeamOptedOut &&
    !timerExpired;

  const shortlistSet = React.useMemo(() => new Set(shortlistIds), [shortlistIds]);
  const starredUpNext = upcomingPlayers.find((u) => shortlistSet.has(u.id)) ?? null;
  const jumpBase = leader ? bid : (player?.base ?? 0);

  const leadColor = displayedLeader ? teamColor(displayedLeader).bg : "#FF6B1A";

  return (
    <div
      className="stage"
      aria-label="Current lot"
      style={{ "--lead-color": leadColor } as React.CSSProperties}
    >
      {stampText && (
        <div className="stamp" aria-live="assertive">
          <div className="stamp-frame">
            <div className="stamp-word">SOLD</div>
            <div className="stamp-sub">{stampText.replace(/^SOLD:\s*/, "")}</div>
          </div>
        </div>
      )}

      <div className="float-reactions" aria-hidden="true">
        {floatingReactions.map((r) => (
          <span key={r.id} className="float-emoji">
            {r.symbol}
          </span>
        ))}
      </div>

      <div className="stage-player">
        {starredUpNext && (
          <div className="shortlist-alert" role="status">
            Shortlisted target coming up: <strong>{starredUpNext.name}</strong> ({starredUpNext.role})
          </div>
        )}
        {player && (
          <>
            <div className="player-top-meta">
              <span className="role-tag">
                <RoleIcon role={player.role} />
                {player.role}
              </span>
              <CountryPill nationality={player.nationality} overseas={player.overseas} />
              <span className="player-flag">
                {player.nationality || (player.overseas ? "Overseas" : "Indian")}
              </span>
              {player.age && <span className="player-flag num">Age {player.age}</span>}
              {roundNumber > 1 && <span className="tag-host">Round {roundNumber}</span>}
              {isStarred && <span className="tag-star">Shortlisted</span>}
            </div>
            <div className="player-name-row">
              <h1 className={`player-name ${isStarred ? "is-starred" : ""}`}>{player.name}</h1>
              <div className="entry-opts" style={{ flexWrap: "nowrap" }}>
                <button
                  type="button"
                  className={`btn-sm ${isStarred ? "btn-primary" : "btn-ghost"}`}
                  onClick={() => onToggleStar(player.id)}
                  aria-pressed={isStarred}
                >
                  {isStarred ? "Starred" : "Star"}
                </button>
                <button
                  type="button"
                  className="btn-ghost btn-sm"
                  onClick={onOpenSearch}
                >
                  Pool
                </button>
              </div>
            </div>
            <div className="player-specs">
              <div className="player-spec">
                <span className="kicker">Base price</span>
                <span className="player-spec-val is-price num">{formatMoney(player.base)}</span>
              </div>
              <div className="player-spec">
                <span className="kicker">Role rating</span>
                <span className="player-spec-val num">
                  {player.rating === null || player.confidence === 0
                    ? "No recent data"
                    : `${player.rating}${typeof player.confidence === "number" ? ` (${Math.round(player.confidence * 100)}%)` : ""}`}
                </span>
              </div>
              {typeof player.stats?.recentFormIndex === "number" && (
                <div className="player-spec">
                  <span className="kicker">Form (2025/26)</span>
                  <span className="player-spec-val num">
                    {Math.round(player.stats.recentFormIndex)}
                  </span>
                </div>
              )}
            </div>
            {player.stats && (
              <div className="stats-line num">
                {player.stats.matches ?? 0} IPL matches
                {typeof player.stats.runs === "number"
                  ? ` · ${player.stats.runs} runs (SR ${player.stats.strikeRate ?? "-"})`
                  : ""}
                {typeof player.stats.wickets === "number" && player.stats.wickets > 0
                  ? ` · ${player.stats.wickets} wkts (Eco ${player.stats.economy ?? "-"})`
                  : ""}
              </div>
            )}
          </>
        )}
      </div>

      <div className="bid-stage">
        <div className="bid-hero">
          <span className="kicker">
            {isBidPending
              ? "Submitting bid..."
              : displayedLeader
                ? "Current bid"
                : "Opening base"}
          </span>
          <div ref={bidPriceRef} className={`bid-price ${isBidPending ? "is-pending" : ""}`}>
            {formatMoney(displayedPrice)}
          </div>
          <div className="leader-strip">
            {displayedLeader ? (
              <>
                <TeamBadge id={displayedLeader} />
                <span className="leader-value is-active">
                  {isBidPending
                    ? `${displayedLeader} pending...`
                    : `${displayedLeader} leads${displayedLeaderName ? ` · ${displayedLeaderName}` : ""}`}
                </span>
              </>
            ) : (
              <span className="leader-value">No bids yet</span>
            )}
          </div>
        </div>

        <CountdownRing
          roomCode={roomCode}
          lot={lot}
          lotEndsAt={lotEndsAt}
          timerMs={rules.timer}
          extendMs={rules.extend}
          isPaused={isPaused}
          pausedRemainingMs={pausedRemainingMs}
          leader={leader}
          clockOffsetRef={clockOffsetRef}
          soundRef={soundRef}
          dockSubRef={dockSubRef}
          onExpiredStateChange={onExpiredStateChange}
          onFinalize={onFinalize}
        />
      </div>

      <div className="stage-actions">
        <div className="bid-btn-row">
          <button
            type="button"
            className={`btn-primary bid-btn-desktop ${isBidPending ? "is-pending" : ""}`}
            onClick={onBid}
            disabled={!canBid}
          >
            {isBidPending
              ? `Bidding ${formatMoney(pendingAmount ?? next)}...`
              : isSpectator
                ? "Spectating (watch only)"
                : !mineTeam
                  ? "No franchise selected"
                  : isPaused
                    ? "Auction paused"
                    : isMyTeamOptedOut
                      ? "Opted out for this lot"
                      : isLeaderMine
                        ? "You hold the highest bid"
                        : timerExpired
                          ? "Closing lot..."
                          : `Bid ${formatMoney(next)}`}
          </button>
          <button
            type="button"
            className="pass-btn"
            onClick={onPass}
            disabled={
              isBidPending ||
              actionBusy ||
              isSpectator ||
              !mineTeam ||
              isPaused ||
              isLeaderMine ||
              isMyTeamOptedOut
            }
          >
            {isMyTeamOptedOut ? "Opted out" : "Not interested"}
          </button>
        </div>

        {!isSpectator && mineTeam && (
          <div className="jump-bid-row" role="group" aria-label="Quick jump bids">
            <span className="kicker">Jump raise:</span>
            {JUMP_RAISES.map((jr) => {
              const target = Math.max(next, jumpBase + jr.add);
              const affordable = target <= maxAffordableBid;
              return (
                <button
                  key={jr.label}
                  type="button"
                  className="btn-ghost btn-sm jump-btn num"
                  disabled={!canBid || !affordable || target < next}
                  onClick={() => onJumpBid(target)}
                  title={`Jump bid directly to ${formatMoney(target)}`}
                >
                  {jr.label} ({formatMoney(target)})
                </button>
              );
            })}
          </div>
        )}

        <div className="stage-action-meta">
          <span className="num">
            {mineTeam
              ? `Purse: ${formatMoney(mineTeam.purse)} · Max safe bid: ${formatMoney(maxAffordableBid)}`
              : "Spectating"}
          </span>
          {isHost && (
            <div className="entry-opts">
              <button type="button" className="btn-ghost btn-sm" onClick={onPauseToggle}>
                {isPaused ? "Resume" : "Pause"}
              </button>
              <button type="button" className="btn-ghost btn-sm" onClick={onSkip}>
                Skip lot
              </button>
              {unsoldCount > 0 && (
                <button
                  type="button"
                  className="btn-ghost btn-sm"
                  onClick={onStartAccelerated}
                >
                  Re-auction ({unsoldCount})
                </button>
              )}
              <button
                type="button"
                className="btn-danger btn-sm"
                onClick={() => {
                  if (!confirmEnd) {
                    setConfirmEnd(true);
                    if (confirmTimerRef.current) window.clearTimeout(confirmTimerRef.current);
                    confirmTimerRef.current = window.setTimeout(() => setConfirmEnd(false), 3500);
                  } else {
                    setConfirmEnd(false);
                    onEndAuction();
                  }
                }}
              >
                {confirmEnd ? "Confirm end" : "End auction"}
              </button>
            </div>
          )}
        </div>

        <div className="inc-legend num">
          Increments: &lt;₹1 Cr +{formatMoney(rules.increments.under100)} · &lt;₹2 Cr +
          {formatMoney(rules.increments.under200)} · &lt;₹5 Cr +
          {formatMoney(rules.increments.under500)} · ₹5 Cr+ +
          {formatMoney(rules.increments.over500)} · Keys: Space/B bid, P pass, S star
        </div>

        {lotBids.length > 0 && (
          <div className="lot-bids">
            <span className="kicker">Current lot bid history</span>
            <div className="lot-bids-list">
              {lotBids.slice(0, 6).map((b) => (
                <span key={b.id} className="lot-bid-chip num">
                  {b.teamId}: {formatMoney(b.amount)}
                </span>
              ))}
            </div>
          </div>
        )}

        {upcomingPlayers.length > 0 && (
          <div className="lot-bids">
            <span className="kicker">Up next</span>
            <div className="lot-bids-list">
              {upcomingPlayers.slice(0, 4).map((up) => (
                <span
                  key={up.id}
                  className={`lot-bid-chip num ${shortlistSet.has(up.id) ? "is-starred-chip" : ""}`}
                >
                  {shortlistSet.has(up.id) ? "★ " : ""}
                  {up.name} ({up.role} · {formatMoney(up.base)})
                </span>
              ))}
            </div>
          </div>
        )}
      </div>
    </div>
  );
});
