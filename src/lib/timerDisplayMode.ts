import { loadDisplayPrefs, saveDisplayPrefs, type DisplayPrefs } from "./displayPrefs";

export const TIMER_DISPLAY_MODES = [
  { id: "number", label: "Number", description: "An exact countdown with less visual detail." },
  { id: "blocks", label: "Blocks", description: "Milestones without large changing digits." },
  { id: "number-blocks", label: "Number + blocks", description: "Exact time and progress milestones." },
  { id: "carrier", label: "Carrier", description: "Sand or rocks move between piles as time passes." },
  { id: "ambient-fill", label: "Ambient fill", description: "A stationary circle fills as time passes, without a breathing rhythm." },
] as const;
export type TimerDisplayMode = typeof TIMER_DISPLAY_MODES[number]["id"];
export const TIMER_DISPLAY_MODE_KEY = "stillpoint_timer_display_mode";
export const DEFAULT_TIMER_DISPLAY_MODE: TimerDisplayMode = "number-blocks";
export function isTimerDisplayMode(value: unknown): value is TimerDisplayMode {
  return TIMER_DISPLAY_MODES.some(mode => mode.id === value);
}
export function legacyTimerDisplayMode(prefs: Pick<DisplayPrefs, "showTimer" | "showBlockGrid" | "sandAnimation">): TimerDisplayMode {
  if (prefs.sandAnimation) return "carrier";
  if (!prefs.showTimer && prefs.showBlockGrid) return "blocks";
  return prefs.showTimer && prefs.showBlockGrid ? "number-blocks" : "number";
}
/** Reading does not overwrite a future version/ID or destroy the legacy record. */
export function loadTimerDisplayMode(prefs = loadDisplayPrefs()): TimerDisplayMode {
  if (typeof window === "undefined") return DEFAULT_TIMER_DISPLAY_MODE;
  try {
    const raw = localStorage.getItem(TIMER_DISPLAY_MODE_KEY);
    if (!raw) return legacyTimerDisplayMode(prefs);
    const saved = JSON.parse(raw);
    return saved?.version === 1 && isTimerDisplayMode(saved.mode) ? saved.mode : DEFAULT_TIMER_DISPLAY_MODE;
  } catch { return DEFAULT_TIMER_DISPLAY_MODE; }
}
/** Only explicit user choices replace the versioned record. */
export function saveTimerDisplayMode(mode: TimerDisplayMode): void {
  if (typeof window === "undefined") return;
  try { localStorage.setItem(TIMER_DISPLAY_MODE_KEY, JSON.stringify({ version: 1, mode })); } catch { /* In-memory choice still works. */ }
  const prefs = loadDisplayPrefs();
  saveDisplayPrefs({ ...prefs, showTimer: mode !== "blocks", sandAnimation: mode === "carrier" });
}
export function resolvedTimerDisplayMode(mode: TimerDisplayMode, minimal: boolean, buddy: boolean): TimerDisplayMode {
  if (minimal) return "number";
  return buddy ? DEFAULT_TIMER_DISPLAY_MODE : mode;
}

/** Shared progress contract for the ambient renderer; no clock or session side effects. */
export function timerFillFraction(elapsed: number, total: number): number {
  if (!Number.isFinite(total) || total <= 0 || !Number.isFinite(elapsed)) return 0;
  return Math.min(1, Math.max(0, elapsed / total));
}
