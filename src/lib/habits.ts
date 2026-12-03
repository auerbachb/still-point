import { addDaysToIsoDate, todayLocalIsoDate, isValidSessionCalendarDate } from "./sessionCalendar";

export const HABIT_DAYS = 35;
export const HABIT_COLORS = ["#40d988", "#d9ad63", "#81a9e8", "#bf93d9", "#df8f89"] as const;
export type Habit = { id: string; name: string; color: string };
export type HabitCompletion = { habitId: string; completionDate: string };

/** Ordinary calendar days; the meditation practice-day grace period is unrelated. */
export function habitDays(end = todayLocalIsoDate()): string[] {
  if (!isValidSessionCalendarDate(end)) throw new Error("Invalid calendar day");
  return Array.from({ length: HABIT_DAYS }, (_, index) => addDaysToIsoDate(end, index - HABIT_DAYS + 1));
}

export function habitInput(value: unknown): { name: string; color: string } | null {
  if (!value || typeof value !== "object") return null;
  const { name, color = HABIT_COLORS[0] } = value as Record<string, unknown>;
  if (typeof name !== "string" || !name.trim() || name.trim().length > 100) return null;
  if (typeof color !== "string" || !/^#[a-f\d]{6}$/i.test(color)) return null;
  return { name: name.trim(), color: color.toLowerCase() };
}
