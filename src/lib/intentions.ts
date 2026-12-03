import { GRACE_CUTOFF_HOUR, tracksCredited, type PracticeDaySit } from "./sessionCalendar";

export const DEFAULT_INTENTION_PREFERENCES = {
  activeIntentionId: null as string | null,
  remindersEnabled: false,
  useNoteInReminders: false,
  morningHour: 12,
  eveningHour: 19,
  stopHour: 22,
  tz: "UTC",
};
export type IntentionPreferences = typeof DEFAULT_INTENTION_PREFERENCES;
export type Intention = { id: string; title: string; details: string; archived: boolean };
export type IntentionNote = { id: string; intentionId: string; body: string; createdAt: string };
export type IntentionState = { intentions: Intention[]; selected: Intention | null; preferences: IntentionPreferences; hasPreferences: boolean; notes: IntentionNote[]; pushEnabled: boolean; telegramConnected: boolean; telegramConfigured: boolean };
export const isIntentionId = (value: unknown): value is string => typeof value === "string" && /^[a-f\d]{8}(-[a-f\d]{4}){3}-[a-f\d]{12}$/i.test(value);

export function intentionInput(value: unknown): { title: string; details: string } | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const { title, details = "" } = value as Record<string, unknown>;
  if (typeof title !== "string" || !title.trim() || title.trim().length > 80 || typeof details !== "string" || details.trim().length > 2000) return null;
  return { title: title.trim(), details: details.trim() };
}

export function intentionPreferenceInput(value: unknown): IntentionPreferences | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const p = value as IntentionPreferences;
  if (p.activeIntentionId !== null && !isIntentionId(p.activeIntentionId)) return null;
  if (typeof p.remindersEnabled !== "boolean" || typeof p.useNoteInReminders !== "boolean" || typeof p.tz !== "string" || p.tz.length > 64) return null;
  if (![p.morningHour, p.eveningHour, p.stopHour].every(Number.isInteger) || p.morningHour < GRACE_CUTOFF_HOUR || p.morningHour >= p.eveningHour || p.eveningHour >= p.stopHour || p.stopHour > 24) return null;
  try { new Intl.DateTimeFormat("en", { timeZone: p.tz }).format(); } catch { return null; }
  if (p.remindersEnabled && !p.activeIntentionId) return null;
  return { activeIntentionId: p.activeIntentionId, remindersEnabled: p.remindersEnabled, useNoteInReminders: p.useNoteInReminders, morningHour: p.morningHour, eveningHour: p.eveningHour, stopHour: p.stopHour, tz: p.tz };
}

/** Only the day's completed standard sits credit the morning/evening tracks. */
export function dueIntentionPeriods(user: { dualTrackEnabled: boolean; longSessionPeriod: string }, completedSits: PracticeDaySit[], hour: number, prefs: Pick<IntentionPreferences, "morningHour" | "eveningHour" | "stopHour">): Array<"morning" | "evening"> {
  if (hour >= prefs.stopHour) return [];
  const credited = completedSits.filter(s => s.completed && s.sessionType === "standard").map(tracksCredited);
  const primaryDone = credited.some(s => s.primary);
  const secondaryDone = credited.some(s => s.second);
  const primaryIsMorning = user.longSessionPeriod !== "pm";
  const result: Array<"morning" | "evening"> = [];
  if (hour >= prefs.morningHour && (primaryIsMorning ? !primaryDone : user.dualTrackEnabled && !secondaryDone)) result.push("morning");
  if (hour >= prefs.eveningHour && (primaryIsMorning ? user.dualTrackEnabled && !secondaryDone : !primaryDone)) result.push("evening");
  return result;
}

/** User-authored note content leaves the app only after an explicit opt-in. */
export function intentionReminderBody(title: string, periods: Array<"morning" | "evening">, note?: string | null): string {
  const goal = title.replace(/\s+/g, " ").trim().slice(0, 80);
  const detail = note?.replace(/\s+/g, " ").trim().slice(0, 140);
  return `A moment for ${goal}. ${detail ? `${detail} ` : ""}Your ${periods.join(" and ")} sit${periods.length > 1 ? "s are" : " is"} still waiting.`;
}
