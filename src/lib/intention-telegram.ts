import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import { sql } from "drizzle-orm";
import { db } from "@/db";

export const TELEGRAM_LINK_LIFETIME_MS = 10 * 60 * 1000;
export const hashTelegramLink = (token: string) => createHash("sha256").update(token).digest("hex");
export const newTelegramLinkToken = () => randomBytes(24).toString("base64url");

export function validTelegramWebhookSecret(header: string | null): boolean {
  const secret = process.env.TELEGRAM_WEBHOOK_SECRET;
  if (!secret || !header) return false;
  const expected = Buffer.from(secret);
  const actual = Buffer.from(header);
  return actual.length === expected.length && timingSafeEqual(actual, expected);
}

/** Atomically consumes the token and transfers this private chat from any old
 * account. No chat ID supplied by a browser is trusted. Replays do nothing. */
export async function claimTelegramLink(token: string, chatId: string, now = new Date()): Promise<boolean> {
  const result = await db.execute(sql`
    WITH candidate AS (
      SELECT user_id FROM intention_telegram_links
      WHERE pending_token_hash = ${hashTelegramLink(token)} AND expires_at > ${now.toISOString()}::timestamptz
      FOR UPDATE
    ), removed AS (
      DELETE FROM intention_telegram_links
      WHERE chat_id = ${chatId} AND user_id <> (SELECT user_id FROM candidate)
      RETURNING user_id
    ), linked AS (
      UPDATE intention_telegram_links
      SET chat_id = ${chatId}, pending_token_hash = NULL, expires_at = NULL
      WHERE user_id = (SELECT user_id FROM candidate) AND (SELECT count(*) FROM removed) >= 0
      RETURNING user_id
    ) SELECT user_id FROM linked
  `);
  return result.rows.length === 1;
}

export async function sendTelegramMessage(chatId: string, text: string): Promise<{ delivered: boolean }> {
  const token = process.env.TELEGRAM_BOT_TOKEN;
  if (!token) return { delivered: false };
  try {
    const response = await fetch(`https://api.telegram.org/bot${token}/sendMessage`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ chat_id: chatId, text, link_preview_options: { is_disabled: true } }),
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) return { delivered: false };
    const result = await response.json();
    return { delivered: result.ok === true };
  } catch {
    // Fetch errors can include the URL, which contains the bot token. Never log it.
    return { delivered: false };
  }
}
