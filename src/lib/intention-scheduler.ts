import { and, desc, eq } from "drizzle-orm";
import { db } from "@/db";
import { intentions, intentionPreferences, intentionNotes, intentionTelegramLinks, notificationDispatches, notificationPreferences, sessions, users } from "@/db/schema";
import { getLocalParts, isInQuietHours } from "./notification-scheduler";
import { dueIntentionPeriods, intentionReminderBody } from "./intentions";
import { isUserSessionActive } from "./notifications/session-active";
import { sendIntentionReminderNotification } from "./notifications";
import { sendTelegramMessage } from "./intention-telegram";

/** Each channel claims its own hour. A failed Telegram send cannot cause an
 * accepted push to be sent again, and concurrent cron calls cannot double-send. */
export async function dispatchDueIntentionReminders(now = new Date()) {
  const candidates = await db.select({ prefs: intentionPreferences, intention: intentions, user: { id: users.id, dualTrackEnabled: users.dualTrackEnabled, longSessionPeriod: users.longSessionPeriod }, push: notificationPreferences, telegram: intentionTelegramLinks })
    .from(intentionPreferences)
    .innerJoin(intentions, and(eq(intentions.id, intentionPreferences.activeIntentionId), eq(intentions.userId, intentionPreferences.userId)))
    .innerJoin(users, eq(users.id, intentionPreferences.userId))
    .leftJoin(notificationPreferences, eq(notificationPreferences.userId, intentionPreferences.userId))
    .leftJoin(intentionTelegramLinks, eq(intentionTelegramLinks.userId, intentionPreferences.userId))
    .where(and(eq(intentionPreferences.remindersEnabled, true), eq(intentions.archived, false)));
  let delivered = 0;
  let failed = 0;
  for (const candidate of candidates) {
    const { prefs, intention, user, push, telegram } = candidate;
    try {
      const local = getLocalParts(now, prefs.tz);
      if (isInQuietHours(local.minutesSinceMidnight, push?.quietHoursStart ?? null, push?.quietHoursEnd ?? null) || await isUserSessionActive(user.id, now)) continue;
      const completed = await db.select({ completed: sessions.completed, sessionType: sessions.sessionType, track: sessions.track, combined: sessions.combined })
        .from(sessions).where(and(eq(sessions.userId, user.id), eq(sessions.sessionDate, local.dateKey), eq(sessions.completed, true), eq(sessions.sessionType, "standard")));
      const periods = dueIntentionPeriods(user, completed, local.hour, prefs);
      if (!periods.length) continue;
      let note: string | null = null;
      if (prefs.useNoteInReminders) {
        const [latest] = await db.select({ body: intentionNotes.body }).from(intentionNotes)
          .where(and(eq(intentionNotes.userId, user.id), eq(intentionNotes.intentionId, intention.id)))
          .orderBy(desc(intentionNotes.createdAt)).limit(1);
        note = latest?.body ?? null;
      }
      const body = intentionReminderBody(intention.title, periods, note);
      const windowKey = `${local.dateKey}:${String(local.hour).padStart(2, "0")}`;
      const channels: Array<{ type: string; send: () => Promise<{ delivered: boolean }> }> = [];
      if (push?.pushEnabled) channels.push({ type: "intention_push", send: () => sendIntentionReminderNotification({ recipientUserId: user.id, body }) });
      if (telegram?.chatId) channels.push({ type: "intention_telegram", send: async () => {
        if (await isUserSessionActive(user.id, now)) return { delivered: false };
        return sendTelegramMessage(telegram.chatId!, body);
      } });
      for (const channel of channels) {
        const [claim] = await db.insert(notificationDispatches).values({ userId: user.id, notificationType: channel.type, windowKey })
          .onConflictDoNothing().returning({ id: notificationDispatches.id });
        if (!claim) continue;
        let accepted = false;
        try { accepted = (await channel.send()).delivered; } catch { /* Retry this channel on the next cron tick. */ }
        if (accepted) delivered++;
        else {
          await db.delete(notificationDispatches).where(eq(notificationDispatches.id, claim.id));
          failed++;
        }
      }
    } catch {
      // Do not log private intention/note content or provider URLs.
      console.error("Intention reminder candidate failed", { userId: user.id });
      failed++;
    }
  }
  return { scanned: candidates.length, delivered, failed };
}
