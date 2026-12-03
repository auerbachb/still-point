import { afterEach, describe, expect, test, vi } from "vitest";
import { hashTelegramLink, newTelegramLinkToken, sendTelegramMessage, validTelegramWebhookSecret } from "./intention-telegram";

afterEach(() => { vi.unstubAllEnvs(); vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe("Telegram transport and linking primitives", () => {
  test("tokens fit Telegram's start parameter and only hashes need storage", () => {
    const token = newTelegramLinkToken();
    expect(token).toMatch(/^[A-Za-z\d_-]{32}$/);
    expect(hashTelegramLink(token)).toHaveLength(64);
    expect(hashTelegramLink(token)).not.toBe(token);
    expect(newTelegramLinkToken()).not.toBe(token);
  });
  test("webhook authentication rejects missing, wrong and mismatched-length secrets", () => {
    vi.stubEnv("TELEGRAM_WEBHOOK_SECRET", "test-webhook-secret");
    expect(validTelegramWebhookSecret("test-webhook-secret")).toBe(true);
    expect(validTelegramWebhookSecret(null)).toBe(false);
    expect(validTelegramWebhookSecret("x")).toBe(false);
    expect(validTelegramWebhookSecret("wrong-webhook-value")).toBe(false);
  });
  test("sends plain text to the fixed Telegram API and verifies acceptance", async () => {
    vi.stubEnv("TELEGRAM_BOT_TOKEN", "12345:test-token");
    const fetcher = vi.fn().mockResolvedValue(new Response(JSON.stringify({ ok: true }), { status: 200 }));
    vi.stubGlobal("fetch", fetcher);
    expect(await sendTelegramMessage("12345", "A moment for <my goal>." )).toEqual({ delivered: true });
    expect(fetcher.mock.calls[0][0]).toBe("https://api.telegram.org/bot12345:test-token/sendMessage");
    expect(JSON.parse(fetcher.mock.calls[0][1].body)).toEqual({ chat_id: "12345", text: "A moment for <my goal>.", link_preview_options: { is_disabled: true } });
  });
  test("missing configuration and rejected sends do not report delivery", async () => {
    vi.stubEnv("TELEGRAM_BOT_TOKEN", "");
    const fetcher = vi.fn(); vi.stubGlobal("fetch", fetcher);
    expect(await sendTelegramMessage("12345", "Test")).toEqual({ delivered: false });
    expect(fetcher).not.toHaveBeenCalled();
    vi.stubEnv("TELEGRAM_BOT_TOKEN", "12345:test-token");
    fetcher.mockResolvedValueOnce(new Response("Unavailable", { status: 503 }));
    expect(await sendTelegramMessage("12345", "Test")).toEqual({ delivered: false });
    fetcher.mockResolvedValueOnce(new Response(JSON.stringify({ ok: false }), { status: 200 }));
    expect(await sendTelegramMessage("12345", "Test")).toEqual({ delivered: false });
  });
  test("network errors never log the token-bearing provider URL", async () => {
    vi.stubEnv("TELEGRAM_BOT_TOKEN", "12345:test-token");
    vi.stubGlobal("fetch", vi.fn().mockRejectedValue(new Error("https://api.telegram.org/bot12345:test-token/sendMessage")));
    const logger = vi.spyOn(console, "error");
    expect(await sendTelegramMessage("12345", "Test")).toEqual({ delivered: false });
    expect(logger).not.toHaveBeenCalled();
  });
});
