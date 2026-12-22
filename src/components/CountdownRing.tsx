"use client";

import React, { useEffect, useRef } from "react";
import { playTickSound, type SoundSettings } from "@/lib/sound";

const RING_R = 54;
const RING_C = 2 * Math.PI * RING_R;

interface CountdownRingProps {
  roomCode: string;
  lot: number;
  lotEndsAt: string | null;
  timerMs: number;
  extendMs: number;
  isPaused: boolean;
  pausedRemainingMs: number | null;
  leader: string | null;
  clockOffsetRef: React.MutableRefObject<number>;
  soundRef: React.MutableRefObject<SoundSettings>;
  dockSubRef: React.RefObject<HTMLDivElement | null>;
  onExpiredStateChange: (expired: boolean) => void;
  onFinalize: (code: string, lotKey: string) => void;
}

export const CountdownRing = React.memo(function CountdownRing({
  roomCode,
  lot,
  lotEndsAt,
  timerMs,
  extendMs,
  isPaused,
  pausedRemainingMs,
  leader,
  clockOffsetRef,
  soundRef,
  dockSubRef,
  onExpiredStateChange,
  onFinalize,
}: CountdownRingProps) {
  const clockNumRef = useRef<HTMLDivElement | null>(null);
  const clockRingRef = useRef<SVGCircleElement | null>(null);
  const clockWrapRef = useRef<HTMLDivElement | null>(null);
  const lastTickSecRef = useRef<number | null>(null);
  const lastExpiredRef = useRef(false);

  useEffect(() => {
    lastTickSecRef.current = null;
    if (lastExpiredRef.current) {
      lastExpiredRef.current = false;
      onExpiredStateChange(false);
    }
  }, [lot, lotEndsAt, isPaused, onExpiredStateChange]);

  useEffect(() => {
    if (isPaused) {
      const pausedSecs = Math.ceil((pausedRemainingMs ?? 0) / 1000);
      if (clockNumRef.current) clockNumRef.current.textContent = String(pausedSecs);
      if (clockWrapRef.current) clockWrapRef.current.classList.add("is-paused");
      if (dockSubRef.current) dockSubRef.current.textContent = "PAUSED";
      return;
    }

    if (!lotEndsAt) return;
    if (clockWrapRef.current) clockWrapRef.current.classList.remove("is-paused");

    const endMs = new Date(lotEndsAt).getTime();
    const lotKey = `${roomCode}:${lot}:${lotEndsAt}`;

    const tick = () => {
      const serverNowApprox = Date.now() + clockOffsetRef.current;
      const remainingMs = Math.max(0, endMs - serverNowApprox);
      const secs = Math.ceil(remainingMs / 1000);
      const ratio = Math.max(0, Math.min(1, remainingMs / Math.max(1000, timerMs)));
      const urgent = remainingMs > 0 && remainingMs <= Math.max(3000, extendMs);

      if (clockNumRef.current) clockNumRef.current.textContent = String(secs);
      if (clockRingRef.current) {
        clockRingRef.current.style.strokeDashoffset = (RING_C * (1 - ratio)).toFixed(2);
      }
      if (clockWrapRef.current) clockWrapRef.current.classList.toggle("is-urgent", urgent);
      if (dockSubRef.current) {
        dockSubRef.current.textContent = `${leader ? `${leader} · ` : ""}${secs}s left`;
      }

      if (secs > 0 && secs <= 3 && lastTickSecRef.current !== secs) {
        lastTickSecRef.current = secs;
        playTickSound(soundRef.current);
      }

      const expired = remainingMs <= 0;
      if (expired !== lastExpiredRef.current) {
        lastExpiredRef.current = expired;
        onExpiredStateChange(expired);
      }
      if (expired) {
        onFinalize(roomCode, lotKey);
      }
    };

    tick();
    const id = window.setInterval(tick, 100);
    return () => window.clearInterval(id);
  }, [
    roomCode,
    lot,
    lotEndsAt,
    timerMs,
    extendMs,
    isPaused,
    pausedRemainingMs,
    leader,
    clockOffsetRef,
    soundRef,
    dockSubRef,
    onExpiredStateChange,
    onFinalize,
  ]);

  return (
    <div className="clock-wrap" ref={clockWrapRef} aria-label="Countdown timer">
      <svg className="clock-svg" viewBox="0 0 128 128" aria-hidden="true">
        <circle className="clock-track" cx="64" cy="64" r={RING_R} />
        <circle
          ref={clockRingRef}
          className="clock-progress"
          cx="64"
          cy="64"
          r={RING_R}
          strokeDasharray={RING_C.toFixed(2)}
          strokeDashoffset="0"
        />
      </svg>
      <div className="clock-center">
        <div className="clock-num" ref={clockNumRef}>
          {Math.ceil(timerMs / 1000)}
        </div>
        <div className="clock-unit">{isPaused ? "paused" : "sec"}</div>
      </div>
    </div>
  );
});
