import { and, desc, eq } from "drizzle-orm";
import { db } from "@/db";
import { intentions, intentionPreferences, intentionNotes, intentionTelegramLinks, notificationPreferences } from "@/db/schema";
import { DEFAULT_INTENTION_PREFERENCES } from "./intentions";

export function telegramConfigured(): boolean {
  return Boolean(process.env.TELEGRAM_BOT_TOKEN && process.env.TELEGRAM_WEBHOOK_SECRET && /^[a-z\d_]{5,32}$/i.test(process.env.TELEGRAM_BOT_USERNAME ?? ""));
}

export async function loadIntentionState(userId: string) {
  const rows = await db.select().from(intentions).where(eq(intentions.userId, userId)).orderBy(desc(intentions.createdAt));
  const [saved] = await db.select().from(intentionPreferences).where(eq(intentionPreferences.userId, userId));
  const [push] = await db.select({ enabled: notificationPreferences.pushEnabled }).from(notificationPreferences).where(eq(notificationPreferences.userId, userId));
  const [telegram] = await db.select({ chatId: intentionTelegramLinks.chatId }).from(intentionTelegramLinks).where(eq(intentionTelegramLinks.userId, userId));
  const selected = rows.find(row => row.id === saved?.activeIntentionId && !row.archived) ?? null;
  const preferences = { ...DEFAULT_INTENTION_PREFERENCES, ...saved };
  if (!selected) { preferences.activeIntentionId = null; preferences.remindersEnabled = false; }
  const notes = await db.select().from(intentionNotes).where(eq(intentionNotes.userId, userId)).orderBy(desc(intentionNotes.createdAt)).limit(20);
  return { intentions: rows, selected, preferences, hasPreferences: Boolean(saved), notes, pushEnabled: push?.enabled === true, telegramConnected: Boolean(telegram?.chatId), telegramConfigured: telegramConfigured() };
}

export async function ownedIntention(userId: string, id: string) {
  const [row] = await db.select().from(intentions).where(and(eq(intentions.id, id), eq(intentions.userId, userId), eq(intentions.archived, false)));
  return row ?? null;
}
