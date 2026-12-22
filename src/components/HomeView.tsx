"use client";

import React, { useRef, useState } from "react";
import {
  ALLOWED_TIMER_OPTIONS,
  RULE_PRESETS,
  type RulePresetKey,
} from "@/lib/format";
import type {
  AuctionMode,
  MegaRulesInput,
  PublicRoomSummary,
} from "@/lib/types";

interface HomeViewProps {
  authReady: boolean;
  busy: boolean;
  codeInput: string;
  onCodeInputChange: (val: string) => void;
  publicRooms: PublicRoomSummary[];
  onRefreshLobbies: () => void;
  onCreate: (opts: {
    mode: AuctionMode;
    roomName: string;
    isPrivate: boolean;
    preset: RulePresetKey;
    rules: MegaRulesInput;
    includeClassic: boolean;
  }) => void;
  onQuickPlay: (mode: AuctionMode) => void;
  onJoinCode: (code: string, asSpectator: boolean) => void;
}

const PREVIEW_RING_R = 26;
const PREVIEW_RING_C = 2 * Math.PI * PREVIEW_RING_R;

export const HomeView = React.memo(function HomeView({
  authReady,
  busy,
  codeInput,
  onCodeInputChange,
  publicRooms,
  onRefreshLobbies,
  onCreate,
  onQuickPlay,
  onJoinCode,
}: HomeViewProps) {
  const [mode, setMode] = useState<AuctionMode>("replay_2027");
  const [roomNameInput, setRoomNameInput] = useState("Weekend IPL Auction");
  const [isPrivate, setIsPrivate] = useState(true);
  const [includeClassic, setIncludeClassic] = useState(false);
  const [preset, setPreset] = useState<RulePresetKey>("classic");
  const [timerSec, setTimerSec] = useState<number>(15);
  const [extendSec, setExtendSec] = useState<number>(5);
  const [showSettings, setShowSettings] = useState(false);
  const [showRulesEditor, setShowRulesEditor] = useState(false);
  const [ruleInputs, setRuleInputs] = useState({
    purse: 12000,
    minSquad: 18,
    maxSquad: 25,
    maxOverseas: 8,
    retentions: 0,
    minBase: 30,
    under100: 5,
    under200: 10,
    under500: 20,
    over500: 25,
  });

  const digitRefs = useRef<Array<HTMLInputElement | null>>([]);

  const digits = Array.from({ length: 6 }, (_, i) => {
    const clean = codeInput.replace(/\D/g, "").slice(0, 6);
    return clean[i] ?? "";
  });

  const handleDigitChange = (idx: number, raw: string) => {
    const onlyDigits = raw.replace(/\D/g, "");
    if (!onlyDigits) {
      const next = [...digits];
      next[idx] = "";
      onCodeInputChange(next.join(""));
      return;
    }
    if (onlyDigits.length > 1) {
      const merged = onlyDigits.slice(0, 6);
      onCodeInputChange(merged);
      const focusIdx = Math.min(5, merged.length - 1);
      digitRefs.current[focusIdx]?.focus();
      return;
    }
    const next = [...digits];
    next[idx] = onlyDigits[0];
    onCodeInputChange(next.join(""));
    if (idx < 5) {
      digitRefs.current[idx + 1]?.focus();
    }
  };

  const handleDigitKeyDown = (idx: number, e: React.KeyboardEvent<HTMLInputElement>) => {
    if (e.key === "Backspace" && !digits[idx] && idx > 0) {
      e.preventDefault();
      digitRefs.current[idx - 1]?.focus();
    } else if (e.key === "ArrowLeft" && idx > 0) {
      digitRefs.current[idx - 1]?.focus();
    } else if (e.key === "ArrowRight" && idx < 5) {
      digitRefs.current[idx + 1]?.focus();
    }
  };

  const handleDigitPaste = (e: React.ClipboardEvent<HTMLInputElement>) => {
    const pasted = e.clipboardData.getData("text").replace(/\D/g, "").slice(0, 6);
    if (!pasted) return;
    e.preventDefault();
    onCodeInputChange(pasted);
    const focusIdx = Math.min(5, Math.max(0, pasted.length - 1));
    digitRefs.current[focusIdx]?.focus();
  };

  const applyPreset = (key: RulePresetKey) => {
    setPreset(key);
    const p = RULE_PRESETS[key].rules;
    setTimerSec(p.timerSec ?? 15);
    setExtendSec(p.extendSec ?? 5);
    setRuleInputs({
      purse: p.purse ?? 12000,
      minSquad: p.minSquad ?? 18,
      maxSquad: p.maxSquad ?? 25,
      maxOverseas: p.maxOverseas ?? 8,
      retentions: p.retentions ?? 0,
      minBase: p.minBase ?? 30,
      under100: p.increments?.under100 ?? 5,
      under200: p.increments?.under200 ?? 10,
      under500: p.increments?.under500 ?? 20,
      over500: p.increments?.over500 ?? 25,
    });
  };

  const buildRulesPayload = (): MegaRulesInput =>
    mode === "replay_2027"
      ? { timerSec, extendSec }
      : {
          purse: Number(ruleInputs.purse),
          minSquad: Number(ruleInputs.minSquad),
          maxSquad: Number(ruleInputs.maxSquad),
          maxOverseas: Number(ruleInputs.maxOverseas),
          retentions: Number(ruleInputs.retentions),
          minBase: Number(ruleInputs.minBase),
          timerSec,
          extendSec,
          increments: {
            under100: Number(ruleInputs.under100),
            under200: Number(ruleInputs.under200),
            under500: Number(ruleInputs.under500),
            over500: Number(ruleInputs.over500),
          },
        };

  const settingsSummary = `${isPrivate ? "Private" : "Public"} · ${timerSec}s clock · +${extendSec}s ext${
    mode === "mega" ? ` · ${RULE_PRESETS[preset].label}${includeClassic ? " + Classic" : ""}` : ""
  }`;

  return (
    <section className="home">
      <div className="hero-backdrop">
        <div className="hero">
          <div className="hero-top">
            <div className="hero-copy">
              <div className="hero-tag">Live Multiplayer Auction</div>
              <h1>
                Build your squad. <span className="accent">Own the auction.</span>
              </h1>
              <p className="hero-sub">
                Outbid friends live for real IPL 2027 squads, manage your purse under the clock, and
                build the ultimate XI.
              </p>
            </div>

            <div className="hero-preview" aria-hidden="true">
              <div className="preview-head">
                <span className="preview-live-dot" />
                <span className="kicker">Example Lot · Set 1</span>
                <span className="preview-role">ALL-ROUNDER</span>
              </div>
              <div className="preview-title">Marquee Target</div>
              <div className="preview-body">
                <div>
                  <span className="kicker">Current bid</span>
                  <div className="preview-price num">₹12.5 Cr</div>
                  <div className="preview-leader">
                    <span className="preview-badge" style={{ background: "#1D4ED8", color: "#F1F5FF" }}>
                      MI
                    </span>
                    <span className="preview-leader-txt">MI LEADS</span>
                  </div>
                </div>
                <div className="preview-clock">
                  <svg viewBox="0 0 64 64" width="64" height="64">
                    <circle cx="32" cy="32" r={PREVIEW_RING_R} fill="none" stroke="#1F2533" strokeWidth="5" />
                    <circle
                      cx="32"
                      cy="32"
                      r={PREVIEW_RING_R}
                      fill="none"
                      stroke="#FF6B1A"
                      strokeWidth="5"
                      strokeDasharray={PREVIEW_RING_C.toFixed(2)}
                      strokeDashoffset={(PREVIEW_RING_C * 0.38).toFixed(2)}
                      transform="rotate(-90 32 32)"
                    />
                  </svg>
                  <span className="preview-clock-num num">09</span>
                </div>
              </div>
              <div className="preview-foot">
                <span className="preview-chip">CSK ₹12 Cr</span>
                <span className="preview-chip">RCB ₹12.25 Cr</span>
                <span className="preview-chip is-hot">MI ₹12.5 Cr</span>
              </div>
            </div>
          </div>

          <div className="entry-band">
            <div className="entry-create">
              <span className="kicker">Start a room</span>
              <div className="entry-opts">
                <input
                  type="text"
                  className="entry-name-input"
                  maxLength={30}
                  placeholder="Lobby name (3-30 chars)"
                  aria-label="Lobby name"
                  value={roomNameInput}
                  onChange={(e) => setRoomNameInput(e.target.value)}
                />
                <div className="seg-group" role="group" aria-label="Auction mode">
                  <button
                    type="button"
                    className="seg-btn"
                    aria-pressed={mode === "replay_2027"}
                    onClick={() => setMode("replay_2027")}
                  >
                    IPL 2027
                  </button>
                  <button
                    type="button"
                    className="seg-btn"
                    aria-pressed={mode === "mega"}
                    onClick={() => setMode("mega")}
                  >
                    Mega (593)
                  </button>
                </div>
              </div>

              <div className="entry-cta-row">
                <button
                  type="button"
                  className="btn-primary"
                  onClick={() =>
                    onCreate({
                      mode,
                      roomName: roomNameInput,
                      isPrivate,
                      preset,
                      rules: buildRulesPayload(),
                      includeClassic: mode === "mega" ? includeClassic : false,
                    })
                  }
                  disabled={!authReady || busy}
                >
                  Create room
                </button>
                <button
                  type="button"
                  onClick={() => onQuickPlay(mode)}
                  disabled={!authReady || busy}
                >
                  Quick Play
                </button>
                <button
                  type="button"
                  className="btn-ghost settings-toggle"
                  aria-expanded={showSettings}
                  onClick={() => setShowSettings((v) => !v)}
                >
                  Room settings {showSettings ? "▴" : "▾"}
                </button>
              </div>

              <div className="settings-summary num">{settingsSummary}</div>

              {showSettings && (
                <div className="rules-box">
                  <div className="entry-opts" style={{ justifyContent: "space-between" }}>
                    <div className="seg-group" role="group" aria-label="Room visibility">
                      <button
                        type="button"
                        className="seg-btn"
                        aria-pressed={isPrivate}
                        onClick={() => setIsPrivate(true)}
                      >
                        Private
                      </button>
                      <button
                        type="button"
                        className="seg-btn"
                        aria-pressed={!isPrivate}
                        onClick={() => setIsPrivate(false)}
                      >
                        Public
                      </button>
                    </div>
                    <div className="entry-opts">
                      <span className="kicker">Extend (s):</span>
                      <input
                        id="ext-input"
                        type="number"
                        min={0}
                        max={15}
                        aria-label="Anti-sniping extension seconds"
                        value={extendSec}
                        onChange={(e) => setExtendSec(Number(e.target.value))}
                        style={{ width: 64, minHeight: 38 }}
                      />
                    </div>
                  </div>

                  <div className="entry-opts" style={{ marginTop: 10 }}>
                    <span className="kicker">Lot timer:</span>
                    <div className="seg-group" role="group" aria-label="Lot timer seconds">
                      {ALLOWED_TIMER_OPTIONS.map((sec) => (
                        <button
                          key={sec}
                          type="button"
                          className="seg-btn num"
                          style={{ minHeight: 38 }}
                          aria-pressed={timerSec === sec}
                          onClick={() => setTimerSec(sec)}
                        >
                          {sec}s
                        </button>
                      ))}
                    </div>
                  </div>

                  {mode === "mega" ? (
                    <div style={{ marginTop: 12, borderTop: "1px solid var(--line)", paddingTop: 10 }}>
                      <div className="rules-head">
                        <span className="kicker">Custom rules (not official IPL rules)</span>
                        <div className="entry-opts">
                          {(Object.keys(RULE_PRESETS) as RulePresetKey[]).map((key) => (
                            <button
                              key={key}
                              type="button"
                              className={`seg-btn ${preset === key ? "" : "btn-ghost"}`}
                              style={{ minHeight: 34, border: "1px solid var(--line-strong)" }}
                              aria-pressed={preset === key}
                              onClick={() => applyPreset(key)}
                            >
                              {RULE_PRESETS[key].label}
                            </button>
                          ))}
                          <button
                            type="button"
                            className="btn-ghost btn-sm"
                            onClick={() => setShowRulesEditor((v) => !v)}
                          >
                            {showRulesEditor ? "Hide" : "Edit"}
                          </button>
                        </div>
                      </div>
                      <label className="entry-opts" style={{ marginTop: 8, cursor: "pointer", fontSize: 13 }}>
                        <input
                          type="checkbox"
                          checked={includeClassic}
                          onChange={(e) => setIncludeClassic(e.target.checked)}
                          style={{ width: 18, height: 18, minHeight: 18, accentColor: "var(--cyan)" }}
                        />
                        <span>
                          Include classic players{" "}
                          <span style={{ color: "var(--muted)", fontSize: 12 }}>
                            (+424 past players after active sets)
                          </span>
                        </span>
                      </label>
                      {showRulesEditor && (
                        <div className="rules-grid">
                          <div className="rule-field">
                            <label htmlFor="r-purse">Purse (L)</label>
                            <input
                              id="r-purse"
                              type="number"
                              min={1000}
                              max={50000}
                              value={ruleInputs.purse}
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, purse: Number(e.target.value) }))
                              }
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-min">Min squad</label>
                            <input
                              id="r-min"
                              type="number"
                              min={1}
                              max={30}
                              value={ruleInputs.minSquad}
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, minSquad: Number(e.target.value) }))
                              }
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-max">Max squad</label>
                            <input
                              id="r-max"
                              type="number"
                              min={2}
                              max={35}
                              value={ruleInputs.maxSquad}
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, maxSquad: Number(e.target.value) }))
                              }
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-os">Max OS</label>
                            <input
                              id="r-os"
                              type="number"
                              min={0}
                              max={35}
                              value={ruleInputs.maxOverseas}
                              onChange={(e) =>
                                setRuleInputs((p) => ({
                                  ...p,
                                  maxOverseas: Number(e.target.value),
                                }))
                              }
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-i100">Inc &lt;1 Cr (L)</label>
                            <input
                              id="r-i100"
                              type="number"
                              min={1}
                              max={200}
                              value={ruleInputs.under100}
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, under100: Number(e.target.value) }))
                              }
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-i200">Inc &lt;2 Cr (L)</label>
                            <input
                              id="r-i200"
                              type="number"
                              min={1}
                              max={200}
                              value={ruleInputs.under200}
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, under200: Number(e.target.value) }))
                              }
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-i500">Inc &lt;5 Cr (L)</label>
                            <input
                              id="r-i500"
                              type="number"
                              min={1}
                              max={200}
                              value={ruleInputs.under500}
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, under500: Number(e.target.value) }))
                              }
                            />
                          </div>
                          <div className="rule-field">
                            <label htmlFor="r-iover">Inc 5 Cr+ (L)</label>
                            <input
                              id="r-iover"
                              type="number"
                              min={1}
                              max={200}
                              value={ruleInputs.over500}
                              onChange={(e) =>
                                setRuleInputs((p) => ({ ...p, over500: Number(e.target.value) }))
                              }
                            />
                          </div>
                        </div>
                      )}
                    </div>
                  ) : (
                    <div className="data-note" style={{ marginTop: 10 }}>
                      <strong>IPL 2027 Pre-Auction Mode</strong> — All 10 franchises with 181 retained
                      players, exact starting purses, and the 295-player auction pool.
                    </div>
                  )}
                </div>
              )}
            </div>

            <form
              className="entry-join"
              onSubmit={(e) => {
                e.preventDefault();
                onJoinCode(codeInput, false);
              }}
              noValidate
            >
              <div className="join-head">
                <span className="kicker">Join with invite code</span>
                <span className="join-live-badge num">
                  {publicRooms.length} public {publicRooms.length === 1 ? "room" : "rooms"} open
                </span>
              </div>
              <div className="otp-row">
                <div className="otp-slots" role="group" aria-label="6-digit room code">
                  {digits.map((d, i) => (
                    <input
                      key={i}
                      ref={(el) => {
                        digitRefs.current[i] = el;
                      }}
                      type="text"
                      inputMode="numeric"
                      autoComplete={i === 0 ? "one-time-code" : "off"}
                      maxLength={6}
                      className="otp-slot num"
                      placeholder="•"
                      aria-label={`Invite code digit ${i + 1}`}
                      value={d}
                      onChange={(e) => handleDigitChange(i, e.target.value)}
                      onKeyDown={(e) => handleDigitKeyDown(i, e)}
                      onPaste={handleDigitPaste}
                    />
                  ))}
                </div>
                <button
                  type="submit"
                  className="btn-join-cyan"
                  disabled={!authReady || busy || codeInput.replace(/\D/g, "").length !== 6}
                >
                  Join
                </button>
              </div>
              <div className="join-sub-row">
                <button
                  type="button"
                  className="btn-ghost btn-sm"
                  disabled={!authReady || busy || codeInput.replace(/\D/g, "").length !== 6}
                  onClick={() => onJoinCode(codeInput, true)}
                >
                  Watch as spectator
                </button>
              </div>
              <ol className="how-steps">
                <li><strong>1.</strong> Create a lobby or enter a friend&apos;s code</li>
                <li><strong>2.</strong> Claim one of 10 franchises and ready up</li>
                <li><strong>3.</strong> Outbid the table before the clock hits zero</li>
              </ol>
            </form>
          </div>
        </div>
      </div>

      <div className="lobbies-wrap" aria-label="Public waiting rooms">
        <div className="lobbies-head">
          <h2>Public waiting rooms</h2>
          <div className="entry-opts">
            <span className="kicker num">{publicRooms.length} open</span>
            <button
              type="button"
              className="btn-ghost btn-sm"
              onClick={onRefreshLobbies}
              disabled={!authReady}
            >
              Refresh
            </button>
          </div>
        </div>
        {publicRooms.length === 0 ? (
          <p className="lobby-empty">
            No public waiting rooms right now. Use Quick Play to start one.
          </p>
        ) : (
          <ul className="lobby-list">
            {publicRooms.map((rm) => (
              <li key={rm.code} className="lobby-row">
                <span className="lobby-row-code num">{rm.code}</span>
                <span className="lobby-row-name">{rm.roomName || `Room ${rm.code}`}</span>
                <span className="lobby-row-mode">
                  {rm.mode === "replay_2027" ? "IPL 2027" : "Mega"}
                </span>
                <span className="lobby-row-host">
                  Host: {rm.hostName}
                  {rm.timerSec ? ` · ${rm.timerSec}s` : ""}
                </span>
                <span className="lobby-row-free num">
                  {rm.free} / {rm.total} free
                </span>
                <button
                  type="button"
                  className="btn-sm"
                  style={{ minHeight: 44 }}
                  onClick={() => onJoinCode(rm.code, false)}
                  disabled={busy}
                >
                  Join
                </button>
              </li>
            ))}
          </ul>
        )}
      </div>

      <div className="spec-strip">
        <div className="spec-inner">
          <div className="spec-cell">
            <div className="kicker">IPL 2027 pool</div>
            <div className="spec-val num">295 + 181 ret.</div>
          </div>
          <div className="spec-cell">
            <div className="kicker">Mega active pool</div>
            <div className="spec-val num">593 (+424 classic)</div>
          </div>
          <div className="spec-cell">
            <div className="kicker">Squad budget</div>
            <div className="spec-val is-price num">Up to ₹200 Cr</div>
          </div>
          <div className="spec-cell">
            <div className="kicker">Squad ranking</div>
            <div className="spec-val num">6 Awards + Best XI</div>
          </div>
        </div>
      </div>
      <p className="disclaimer" style={{ padding: "12px 16px" }}>
        Fan project — not affiliated with or endorsed by IPL/BCCI. Historical match stats from
        Cricsheet (ODC-By).
      </p>
    </section>
  );
});
