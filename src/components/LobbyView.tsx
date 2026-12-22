"use client";

import React, { useState } from "react";
import { formatMoney } from "@/lib/format";
import type { ChatMessage, MemberView, RoomRulesView, TeamView } from "@/lib/types";
import { ChatPanel } from "./ChatPanel";
import { TeamBadge, teamColor } from "./TeamBadge";

interface LobbyViewProps {
  code: string;
  roomName: string;
  isPrivate: boolean;
  isHost: boolean;
  hostId?: string;
  myUserId: string | null;
  myRole: string;
  myReady: boolean;
  hasMineTeam: boolean;
  busy: boolean;
  rules: RoomRulesView;
  teams: TeamView[];
  members: MemberView[];
  spectators: MemberView[];
  messages: ChatMessage[];
  onToggleVisibility: () => void;
  onPickTeam: (teamId: string) => void;
  onToggleReady: () => void;
  onLeave: () => void;
  onStartAuction: () => void;
  onTransferHost: (userId: string) => void;
  onKick: (userId: string, name: string) => void;
  onSendChat: (text: string) => Promise<string | null>;
  onReact: (symbol: string) => void;
}

export const LobbyView = React.memo(function LobbyView({
  code,
  roomName,
  isPrivate,
  isHost,
  hostId,
  myUserId,
  myRole,
  myReady,
  hasMineTeam,
  busy,
  rules,
  teams,
  members,
  spectators,
  messages,
  onToggleVisibility,
  onPickTeam,
  onToggleReady,
  onLeave,
  onStartAuction,
  onTransferHost,
  onKick,
  onSendChat,
  onReact,
}: LobbyViewProps) {
  const [copiedCode, setCopiedCode] = useState(false);
  const [copiedLink, setCopiedLink] = useState(false);

  const takenCount = teams.filter((t) => t.taken).length;
  const allSeatedReady =
    takenCount >= 2 && teams.filter((t) => t.taken).every((t) => t.isReady);
  const isSpectator = myRole === "spectator";

  const copyText = async (text: string, onDone: () => void) => {
    try {
      await navigator.clipboard.writeText(text);
      onDone();
    } catch {
      window.prompt("Copy text:", text);
    }
  };

  return (
    <section className="lobby">
      <div className="lobby-head">
        <div>
          <div className="entry-opts">
            <span className="kicker">{rules.label}</span>
            <span className={`vis-tag ${!isPrivate ? "is-public" : ""}`}>
              {!isPrivate ? "Public" : "Private"}
            </span>
          </div>
          <h1 className="lobby-title">{roomName || `Room ${code}`}</h1>
          <div className="lobby-code-row">
            <span className="room-code num">{code}</span>
            <button
              type="button"
              className="btn-sm"
              onClick={() =>
                void copyText(code, () => {
                  setCopiedCode(true);
                  window.setTimeout(() => setCopiedCode(false), 1800);
                })
              }
            >
              {copiedCode ? "Copied" : "Copy code"}
            </button>
            <button
              type="button"
              className="btn-sm"
              onClick={() =>
                void copyText(
                  `${window.location.origin}${window.location.pathname}?room=${encodeURIComponent(code)}`,
                  () => {
                    setCopiedLink(true);
                    window.setTimeout(() => setCopiedLink(false), 1800);
                  }
                )
              }
            >
              {copiedLink ? "Link copied" : "Copy invite link"}
            </button>
            {isHost && (
              <button
                type="button"
                className="btn-ghost btn-sm"
                onClick={onToggleVisibility}
              >
                {!isPrivate ? "Make private" : "Make public"}
              </button>
            )}
          </div>
        </div>
        <div style={{ textAlign: "right" }}>
          <div className="kicker">
            {Math.round(rules.timer / 1000)}s lot · +{Math.round(rules.extend / 1000)}s ext
          </div>
          <div
            style={{ fontFamily: "var(--display)", fontSize: 30, fontWeight: 800 }}
            className="num"
          >
            {takenCount} / 10 Franchises
          </div>
        </div>
      </div>

      <div className="lobby-layout">
        <div>
          <div className="tile-grid">
            {teams.map((t) => {
              const c = teamColor(t.id);
              const isTakenOther = t.taken && !t.isMine;
              const sqLen = t.squadCount ?? t.squad?.length ?? 0;
              return (
                <button
                  key={t.id}
                  type="button"
                  className={`tile ${t.isMine ? "is-mine" : isTakenOther ? "is-taken" : ""}`}
                  style={{ borderTopColor: c.bg }}
                  onClick={() => onPickTeam(t.id)}
                  disabled={busy || isSpectator || isTakenOther}
                  aria-pressed={t.isMine}
                >
                  <div className="tile-top">
                    <TeamBadge id={t.id} size="lg" />
                    {t.isReady ? (
                      <span className="tag-ready">Ready</span>
                    ) : t.isMine ? (
                      <span className="tag-lead">You</span>
                    ) : isTakenOther ? (
                      <span className="kicker">Taken</span>
                    ) : (
                      <span className="kicker">Open</span>
                    )}
                  </div>
                  <div style={{ width: "100%" }}>
                    {t.ownerName && (
                      <div className="tile-owner">
                        {t.ownerName}
                        {t.ownerId === hostId ? " (Host)" : ""}
                      </div>
                    )}
                    <div className="tile-purse num">{formatMoney(t.purse)}</div>
                    <div className="tile-sub num">
                      {sqLen} / {rules.maxSquad} players
                    </div>
                  </div>
                </button>
              );
            })}
          </div>

          <div className="lobby-actions">
            <div className="entry-opts">
              {!isSpectator && hasMineTeam && (
                <button
                  type="button"
                  className={myReady ? "btn-ghost" : "btn-primary"}
                  onClick={onToggleReady}
                  disabled={busy}
                >
                  {myReady ? "Cancel ready" : "Ready up"}
                </button>
              )}
              <button type="button" className="btn-ghost" onClick={onLeave}>
                Exit room
              </button>
            </div>
            {isHost ? (
              <div className="entry-opts">
                <span className="kicker">
                  {takenCount < 2
                    ? "Need 2+ franchises"
                    : !allSeatedReady
                      ? "Waiting for all players ready"
                      : "All ready!"}
                </span>
                <button
                  type="button"
                  className="btn-primary"
                  onClick={onStartAuction}
                  disabled={busy || !allSeatedReady}
                >
                  Start auction
                </button>
              </div>
            ) : (
              <span className="kicker">
                {isSpectator
                  ? "Spectating (watch only)"
                  : "Waiting for host to start once everyone is ready"}
              </span>
            )}
          </div>

          <div className="members-strip">
            <div className="kicker">Seated members ({members.length})</div>
            <ul className="member-list">
              {members.map((m) => (
                <li key={m.userId} className="member-row">
                  <div className="entry-opts">
                    <strong>{m.displayName}</strong>
                    {m.isHost && <span className="tag-host">Host</span>}
                    {m.teamId && <TeamBadge id={m.teamId} size="sm" />}
                    {m.isReady && <span className="tag-ready">Ready</span>}
                  </div>
                  {isHost && m.userId !== myUserId && (
                    <div className="entry-opts">
                      <button
                        type="button"
                        className="btn-ghost btn-sm"
                        onClick={() => onTransferHost(m.userId)}
                      >
                        Make host
                      </button>
                      <button
                        type="button"
                        className="btn-danger btn-sm"
                        onClick={() => onKick(m.userId, m.displayName)}
                      >
                        Kick
                      </button>
                    </div>
                  )}
                </li>
              ))}
            </ul>
            {spectators.length > 0 && (
              <>
                <div className="kicker" style={{ marginTop: 12 }}>
                  Spectators ({spectators.length})
                </div>
                <ul className="member-list">
                  {spectators.map((sp) => (
                    <li key={sp.userId} className="member-row">
                      <span>{sp.displayName}</span>
                      {isHost && (
                        <button
                          type="button"
                          className="btn-danger btn-sm"
                          onClick={() => onKick(sp.userId, sp.displayName)}
                        >
                          Kick
                        </button>
                      )}
                    </li>
                  ))}
                </ul>
              </>
            )}
          </div>
        </div>

        <div className="rules-box" style={{ padding: 0, marginTop: 0 }}>
          <div className="col-head">
            <h2>Lobby Chat</h2>
            <span className="kicker">Last 100</span>
          </div>
          <ChatPanel
            messages={messages}
            onSend={onSendChat}
            onReact={onReact}
            myUserId={myUserId}
            showReactions={false}
          />
        </div>
      </div>
    </section>
  );
});
