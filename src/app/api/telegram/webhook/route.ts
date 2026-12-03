import { NextRequest, NextResponse } from "next/server";
import { withApiHandler } from "@/lib/api/withApiHandler";
import { claimTelegramLink, sendTelegramMessage, validTelegramWebhookSecret } from "@/lib/intention-telegram";

export const POST = withApiHandler("Telegram webhook", async (request: NextRequest) => {
  if (!process.env.TELEGRAM_WEBHOOK_SECRET) return NextResponse.json({ error: "Telegram is not configured" }, { status: 503 });
  if (!validTelegramWebhookSecret(request.headers.get("x-telegram-bot-api-secret-token"))) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  const update = await request.json().catch(() => null);
  const message = update?.message;
  const token = typeof message?.text === "string" ? /^\/start(?:@[a-z\d_]+)? ([a-z\d_-]{32})$/i.exec(message.text.trim())?.[1] : null;
  if (token && message?.chat?.type === "private" && Number.isSafeInteger(message.chat.id) && message.chat.id > 0 && message.from?.id === message.chat.id && message.from?.is_bot !== true) {
    if (await claimTelegramLink(token, String(message.chat.id))) {
      await sendTelegramMessage(String(message.chat.id), "Connected to Still Point. Intention reminders will use this chat only when you turn them on in the app. You can disconnect in Intentions.");
    }
  }
  return NextResponse.json({ ok: true });
}, { logError: label => console.error(`${label} failed`) });
