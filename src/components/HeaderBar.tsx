"use client";

import React from "react";
import type { SoundSettings } from "@/lib/sound";

interface HeaderBarProps {
  sound: SoundSettings;
  onUpdateSound: (patch: Partial<SoundSettings>) => void;
  displayName: string | null;
  onEditName: () => void;
  connState: "ok" | "idle" | "err";
  statusText: string;
  roomCode?: string | null;
  onBrandClick: () => void;
}

export const HeaderBar = React.memo(function HeaderBar({
  sound,
  onUpdateSound,
  displayName,
  onEditName,
  connState,
  statusText,
  roomCode,
  onBrandClick,
}: HeaderBarProps) {
  return (
    <header className="topbar">
      <button
        type="button"
        className="brand"
        onClick={onBrandClick}
        aria-label="Auction Arena Home"
      >
        <span className="brand-bar" aria-hidden="true" />
        <span className="brand-name">Auction Arena</span>
      </button>
      <div className="topbar-right">
        <div className="sound-ctl">
          <button
            type="button"
            className="btn-ghost btn-sm"
            onClick={() => onUpdateSound({ muted: !sound.muted })}
            aria-label={sound.muted ? "Unmute sound" : "Mute sound"}
          >
            {sound.muted ? "Muted" : "Sound"}
          </button>
          <input
            type="range"
            min={0}
            max={1}
            step={0.05}
            value={sound.volume}
            onChange={(e) => onUpdateSound({ volume: Number(e.target.value), muted: false })}
            className="sound-slider"
            aria-label="Volume"
          />
        </div>
        {displayName && (
          <button
            type="button"
            className="name-chip"
            onClick={onEditName}
            title="Change display name"
          >
            {displayName}
          </button>
        )}
        <span className="conn" data-state={connState}>
          <span className="conn-dot" aria-hidden="true" />
          <span>{statusText}</span>
        </span>
        {roomCode && <span className="room-chip num">ROOM {roomCode}</span>}
      </div>
    </header>
  );
});
