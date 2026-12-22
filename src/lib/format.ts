import type { MegaRulesInput } from "./types";

/**
 * Shared money formatter. All values are stored in integer lakhs (₹L).
 * - Below 100 L -> "₹85 L"
 * - 100 L and up -> crores with trailing zeros trimmed:
 *   100 -> "₹1 Cr", 125 -> "₹1.25 Cr", 1000 -> "₹10 Cr", 12000 -> "₹120 Cr", 2050 -> "₹20.5 Cr"
 */
export function formatMoney(lakhs: number): string {
  const n = Math.round(Number(lakhs) || 0);
  const abs = Math.abs(n);
  const sign = n < 0 ? "-" : "";
  if (abs < 100) {
    return `${sign}₹${abs} L`;
  }
  const cr = abs / 100;
  const formatted = cr
    .toFixed(2)
    .replace(/\.00$/, "")
    .replace(/(\.\d)0$/, "$1");
  return `${sign}₹${formatted} Cr`;
}

const PROFANITY_PATTERNS = [
  /\bfuck/i,
  /\bshit/i,
  /\bbitch/i,
  /\basshole/i,
  /\bbastard/i,
  /\bdick\b/i,
  /\bcunt\b/i,
  /\bporn/i,
  /\bnigg/i,
  /\bslut/i,
  /\bwhore/i,
  /\bmadarchod/i,
  /\bbhenchod/i,
  /\bchutiya/i,
  /\bgaand/i,
];

const RESERVED_NAMES = new Set([
  "host",
  "the host",
  "room host",
  "system",
  "admin",
  "administrator",
  "moderator",
  "mod",
  "auctioneer",
  "auction arena",
  "bot",
  "official",
  "support",
]);

export function hasProfanity(text: string): boolean {
  return PROFANITY_PATTERNS.some((re) => re.test(text));
}

export function normalizeTextInput(raw: string): string {
  return String(raw ?? "")
    .replace(/[\u0000-\u001F\u007F]/g, "")
    .replace(/\s+/g, " ")
    .trim();
}

export function validateDisplayName(raw: string): string | null {
  const clean = normalizeTextInput(raw);
  if (!clean) return "Enter a display name to continue.";
  if (clean.length < 2 || clean.length > 20) {
    return "Display name must be 2 to 20 characters.";
  }
  if (!/^[A-Za-z0-9 .,'_-]+$/.test(clean)) {
    return "Use only letters, numbers, spaces, and basic punctuation (. , ' _ -).";
  }
  if (RESERVED_NAMES.has(clean.toLowerCase())) {
    return "That name is reserved. Choose a different display name.";
  }
  if (/\bsystem\b/i.test(clean) || /^host\b/i.test(clean)) {
    return "Names cannot impersonate the Host or System.";
  }
  if (hasProfanity(clean)) {
    return "Please choose a respectful display name.";
  }
  return null;
}

export function validateRoomName(raw: string): string | null {
  const clean = normalizeTextInput(raw);
  if (clean.length < 3 || clean.length > 30) {
    return "Lobby name must be 3 to 30 characters.";
  }
  if (hasProfanity(clean)) {
    return "Please choose a respectful lobby name.";
  }
  return null;
}

export function validateChatText(raw: string): string | null {
  const clean = normalizeTextInput(raw);
  if (!clean) return "Message cannot be empty.";
  if (clean.length > 200) return "Message cannot exceed 200 characters.";
  if (hasProfanity(clean)) return "Message blocked by profanity filter.";
  return null;
}

export const ALLOWED_TIMER_OPTIONS = [10, 15, 20, 30, 45] as const;

export type RulePresetKey = "classic" | "fast" | "big_purse";

export const RULE_PRESETS: Record<
  RulePresetKey,
  { label: string; description: string; rules: MegaRulesInput }
> = {
  classic: {
    label: "Classic",
    description: "₹120 Cr purse · 18–25 squad · 8 OS · 15s clock (+5s)",
    rules: {
      purse: 12000,
      minSquad: 18,
      maxSquad: 25,
      maxOverseas: 8,
      retentions: 0,
      minBase: 30,
      timerSec: 15,
      extendSec: 5,
      increments: { under100: 5, under200: 10, under500: 20, over500: 25 },
    },
  },
  fast: {
    label: "Fast",
    description: "₹100 Cr purse · 15–20 squad · 8 OS · 10s clock (+3s)",
    rules: {
      purse: 10000,
      minSquad: 15,
      maxSquad: 20,
      maxOverseas: 8,
      retentions: 0,
      minBase: 30,
      timerSec: 10,
      extendSec: 3,
      increments: { under100: 10, under200: 20, under500: 25, over500: 50 },
    },
  },
  big_purse: {
    label: "Big purse",
    description: "₹200 Cr purse · 18–25 squad · 10 OS · 20s clock (+5s)",
    rules: {
      purse: 20000,
      minSquad: 18,
      maxSquad: 25,
      maxOverseas: 10,
      retentions: 0,
      minBase: 30,
      timerSec: 20,
      extendSec: 5,
      increments: { under100: 10, under200: 20, under500: 50, over500: 50 },
    },
  },
};

export function escapeCsvCell(value: unknown): string {
  const s = String(value ?? "");
  if (/[",\r\n]/.test(s)) {
    return `"${s.replace(/"/g, '""')}"`;
  }
  return s;
}
