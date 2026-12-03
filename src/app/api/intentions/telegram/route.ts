import { NextResponse } from "next/server";
import { eq } from "drizzle-orm";
import { db } from "@/db";
import { intentionTelegramLinks, intentionPreferences, notificationPreferences } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler } from "@/lib/api/withApiHandler";
import { telegramConfigured } from "@/lib/intention-store";
import { hashTelegramLink, newTelegramLinkToken, TELEGRAM_LINK_LIFETIME_MS } from "@/lib/intention-telegram";

export const POST = withApiHandler("Connect intention Telegram", async () => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  if (!telegramConfigured()) return NextResponse.json({ error: "Telegram is not configured on this deployment" }, { status: 503 });
  const token = newTelegramLinkToken();
  const link = { pendingTokenHash: hashTelegramLink(token), expiresAt: new Date(Date.now() + TELEGRAM_LINK_LIFETIME_MS) };
  await db.insert(intentionTelegramLinks).values({ userId: auth.user.userId, ...link }).onConflictDoUpdate({ target: intentionTelegramLinks.userId, set: link });
  return NextResponse.json({ url: `https://t.me/${process.env.TELEGRAM_BOT_USERNAME}?start=${token}`, expiresInSeconds: TELEGRAM_LINK_LIFETIME_MS / 1000 });
}, { logError: label => console.error(`${label} failed`) });

export const DELETE = withApiHandler("Disconnect intention Telegram", async () => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  await db.delete(intentionTelegramLinks).where(eq(intentionTelegramLinks.userId, auth.user.userId));
  const [push] = await db.select({ enabled: notificationPreferences.pushEnabled }).from(notificationPreferences).where(eq(notificationPreferences.userId, auth.user.userId));
  if (!push?.enabled) await db.update(intentionPreferences).set({ remindersEnabled: false }).where(eq(intentionPreferences.userId, auth.user.userId));
  return NextResponse.json({ disconnected: true });
}, { logError: label => console.error(`${label} failed`) });
