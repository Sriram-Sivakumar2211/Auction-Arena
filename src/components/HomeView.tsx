"use client";

import React, { useState } from "react";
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

  return (
    <section className="home">
      <div className="hero">
        <div className="hero-tag">Live Multiplayer Auction</div>
        <h1>
          Build your squad. <span className="accent">Own the auction.</span>
        </h1>
        <p className="hero-sub">
          Compete with friends anywhere with server-authoritative PostgreSQL bidding, real IPL 2027
          pre-auction squads, a 1,017-player real Mega pool, live chat, and instant sync.
        </p>

        <div className="entry-band">
          <div className="entry-create">
            <span className="kicker">Host or Quick Play</span>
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
                  IPL 2027 (Real)
                </button>
                <button
                  type="button"
                  className="seg-btn"
                  aria-pressed={mode === "mega"}
                  onClick={() => setMode("mega")}
                >
                  Mega (Real 1,017)
                </button>
              </div>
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
            </div>

            <div className="entry-opts">
              <span className="kicker">Lot timer:</span>
              <div className="seg-group" role="group" aria-label="Lot timer seconds">
                {ALLOWED_TIMER_OPTIONS.map((sec) => (
                  <button
                    key={sec}
                    type="button"
                    className="seg-btn num"
                    aria-pressed={timerSec === sec}
                    onClick={() => setTimerSec(sec)}
                  >
                    {sec}s
                  </button>
                ))}
              </div>
              <label className="kicker" htmlFor="ext-input">
                Extend:
              </label>
              <input
                id="ext-input"
                type="number"
                min={0}
                max={15}
                value={extendSec}
                onChange={(e) => setExtendSec(Number(e.target.value))}
                style={{ width: 68, minHeight: 44 }}
              />
            </div>

            {mode === "mega" ? (
              <div className="rules-box">
                <div className="rules-head">
                  <span className="kicker">Custom rules (not official IPL rules)</span>
                  <div className="entry-opts">
                    {(Object.keys(RULE_PRESETS) as RulePresetKey[]).map((key) => (
                      <button
                        key={key}
                        type="button"
                        className={`seg-btn ${preset === key ? "" : "btn-ghost"}`}
                        style={{ minHeight: 36, border: "1px solid var(--line-strong)" }}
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
                      (424 past players in separate sets after the 593 active players)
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
                          setRuleInputs((p) => ({ ...p, maxOverseas: Number(e.target.value) }))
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
              <div className="data-note">
                <strong>Official IPL 2027 pre-auction state</strong> — 181 retained/traded players
                across all 10 teams &amp; 295 eligible pool players from{" "}
                <code>iplt20.com/auction/2027</code>. Stats &amp; 2025/2026 form from Cricsheet
                (ODC-By). Zero sold outcomes preloaded.
              </div>
            )}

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
            </div>
          </div>

          <form
            className="entry-join"
            onSubmit={(e) => {
              e.preventDefault();
              onJoinCode(codeInput, false);
            }}
            noValidate
          >
            <label className="kicker" htmlFor="code-input">
              Have a 6-digit invite code?
            </label>
            <div className="join-row">
              <input
                id="code-input"
                type="text"
                inputMode="numeric"
                autoComplete="one-time-code"
                maxLength={6}
                placeholder="000000"
                value={codeInput}
                onChange={(e) => onCodeInputChange(e.target.value)}
              />
              <button type="submit" disabled={!authReady || busy}>
                Join
              </button>
            </div>
            <button
              type="button"
              className="btn-ghost btn-sm"
              style={{ alignSelf: "flex-start" }}
              disabled={!authReady || busy}
              onClick={() => onJoinCode(codeInput, true)}
            >
              Watch as spectator
            </button>
          </form>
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
            <div className="kicker">Mega real pool</div>
            <div className="spec-val num">1,017 players</div>
          </div>
          <div className="spec-cell">
            <div className="kicker">Money format</div>
            <div className="spec-val is-price num">₹85 L / ₹12 Cr</div>
          </div>
          <div className="spec-cell">
            <div className="kicker">Ranking weights</div>
            <div className="spec-val num">20/20/20/25/10/5</div>
          </div>
        </div>
      </div>
      <p className="disclaimer" style={{ padding: "12px 16px" }}>
        Fan project — not affiliated with or endorsed by IPL/BCCI. Historical stats from Cricsheet
        (ODC-By).
      </p>
    </section>
  );
});
