/** Operator setup only; never runs during build, install, or application startup. */
export {};
const token = process.env.TELEGRAM_BOT_TOKEN;
const secret = process.env.TELEGRAM_WEBHOOK_SECRET;
const endpoint = process.env.TELEGRAM_WEBHOOK_URL;

async function main() {
  if (!token || !secret || !/^[A-Za-z\d_-]{16,256}$/.test(secret) || !endpoint) {
    throw new Error("Set TELEGRAM_BOT_TOKEN, TELEGRAM_WEBHOOK_SECRET (16–256 letters/digits/_/-), and TELEGRAM_WEBHOOK_URL securely before setup.");
  }
  const url = new URL(endpoint);
  if (url.protocol !== "https:" || url.username || url.password || url.pathname !== "/api/telegram/webhook") throw new Error("Use the public HTTPS /api/telegram/webhook endpoint.");
  try {
    const response = await fetch(`https://api.telegram.org/bot${token}/setWebhook`, {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ url: endpoint, secret_token: secret, allowed_updates: ["message"] }),
      signal: AbortSignal.timeout(15_000),
    });
    if (!response.ok || (await response.json()).ok !== true) throw new Error();
  } catch {
    // Provider URLs contain the token. Never print a raw fetch error or response.
    throw new Error("Telegram webhook setup failed. Check the bot credentials, HTTPS endpoint and network access.");
  }
  console.log("Telegram webhook registered. Connect an account through Intentions before enabling reminders.");
}
void main().catch(error => { console.error(error.message); process.exitCode = 1; });
