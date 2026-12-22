"use client";

export type SoundSettings = {
  muted: boolean;
  volume: number; // 0..1
};

const STORAGE_KEY = "aa_sound_settings";

let audioCtx: AudioContext | null = null;
let unlocked = false;

export function loadSoundSettings(): SoundSettings {
  if (typeof window === "undefined") return { muted: false, volume: 0.35 };
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return { muted: false, volume: 0.35 };
    const parsed = JSON.parse(raw) as Partial<SoundSettings>;
    return {
      muted: Boolean(parsed.muted),
      volume:
        typeof parsed.volume === "number" && Number.isFinite(parsed.volume)
          ? Math.max(0, Math.min(1, parsed.volume))
          : 0.35,
    };
  } catch {
    return { muted: false, volume: 0.35 };
  }
}

export function saveSoundSettings(settings: SoundSettings): void {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.setItem(STORAGE_KEY, JSON.stringify(settings));
  } catch {
    // Ignore storage errors
  }
}

export function unlockAudio(): void {
  if (typeof window === "undefined" || unlocked) return;
  try {
    const Ctx =
      window.AudioContext ||
      (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext;
    if (!Ctx) return;
    if (!audioCtx) audioCtx = new Ctx();
    if (audioCtx.state === "suspended") {
      void audioCtx.resume();
    }
    unlocked = true;
  } catch {
    // Audio unavailable
  }
}

function playTone(
  freq: number,
  durationMs: number,
  type: OscillatorType,
  gainPeak: number,
  settings: SoundSettings,
  endFreq?: number,
  delayMs = 0
): void {
  if (settings.muted || settings.volume <= 0 || !audioCtx || audioCtx.state !== "running") return;
  try {
    const start = audioCtx.currentTime + delayMs / 1000;
    const end = start + durationMs / 1000;
    const osc = audioCtx.createOscillator();
    const gain = audioCtx.createGain();
    osc.type = type;
    osc.frequency.setValueAtTime(freq, start);
    if (endFreq !== undefined) {
      osc.frequency.exponentialRampToValueAtTime(Math.max(40, endFreq), end);
    }
    const peak = Math.max(0.001, gainPeak * settings.volume);
    gain.gain.setValueAtTime(0.0001, start);
    gain.gain.linearRampToValueAtTime(peak, start + 0.01);
    gain.gain.exponentialRampToValueAtTime(0.0001, end);
    osc.connect(gain);
    gain.connect(audioCtx.destination);
    osc.start(start);
    osc.stop(end + 0.02);
  } catch {
    // Swallow Web Audio glitches
  }
}

export function playBidSound(settings: SoundSettings): void {
  playTone(620, 55, "triangle", 0.14, settings, 760);
}

export function playSoldSound(settings: SoundSettings): void {
  // Subtle gavel tap + warm ascending chime
  playTone(180, 90, "sine", 0.22, settings, 90, 0);
  playTone(523.25, 160, "triangle", 0.14, settings, undefined, 70);
  playTone(659.25, 220, "triangle", 0.12, settings, undefined, 140);
}

export function playUnsoldSound(settings: SoundSettings): void {
  playTone(300, 140, "sine", 0.1, settings, 220, 0);
}

export function playTickSound(settings: SoundSettings): void {
  playTone(880, 35, "sine", 0.07, settings);
}

export function vibrateLight(ms = 18): void {
  if (typeof navigator === "undefined" || typeof navigator.vibrate !== "function") return;
  try {
    if (window.matchMedia?.("(prefers-reduced-motion: reduce)").matches) return;
    navigator.vibrate(ms);
  } catch {
    // Vibration not permitted
  }
}
