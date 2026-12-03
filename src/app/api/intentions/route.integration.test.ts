import { NextRequest } from "next/server";
import { afterAll, afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { eq } from "drizzle-orm";
import { PGlite } from "@electric-sql/pglite";
import { readFile } from "node:fs/promises";
import { users, intentions, intentionPreferences, intentionNotes, intentionTelegramLinks, notificationPreferences, notificationDispatches, sessions } from "@/db/schema";
import { closeTestDb, getTestDb, type TestDb } from "@/lib/testing/pgliteTestDb";
import { DEFAULT_INTENTION_PREFERENCES } from "@/lib/intentions";

const { getCurrentUser, sendPush, sendTelegram } = vi.hoisted(() => ({ getCurrentUser: vi.fn(), sendPush: vi.fn(), sendTelegram: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({ getCurrentUser }));
vi.mock("@/db", async () => ({ db: await getTestDb() }));
vi.mock("@/lib/notifications", () => ({ sendIntentionReminderNotification: sendPush, sendDailyReminderNotification: vi.fn(), sendMissADayNotification: vi.fn(), sendFailureReasonReminderNotification: vi.fn() }));
vi.mock("@/lib/intention-telegram", async importOriginal => ({ ...await importOriginal<typeof import("@/lib/intention-telegram")>(), sendTelegramMessage: sendTelegram }));
import { GET, POST } from "./route";
import { GET as ACTIVE } from "./active/route";
import { PATCH } from "./[id]/route";
import { POST as NOTE } from "./[id]/notes/route";
import { PUT as PREFS } from "./preferences/route";
import { POST as CONNECT, DELETE as DISCONNECT } from "./telegram/route";
import { POST as WEBHOOK } from "../telegram/webhook/route";
import { dispatchDueIntentionReminders } from "@/lib/intention-scheduler";
import { hashTelegramLink } from "@/lib/intention-telegram";

let db: TestDb;
let seq = 0;
const now = new Date("2026-12-03T18:00:00Z"); // 1pm New York
const context = (id: string) => ({ params: Promise.resolve({ id }) });
function request(method: string, body?: unknown) {
  return new NextRequest("http://test.local/api/intentions", { method, ...(body === undefined ? {} : { body: JSON.stringify(body), headers: { "Content-Type": "application/json" } }) });
}
async function user(dualTrackEnabled = false, longSessionPeriod = "am") {
  seq++;
  const [row] = await db.insert(users).values({ email: `intention-${seq}@test.local`, username: `intention_${seq}`, dualTrackEnabled, longSessionPeriod }).returning();
  getCurrentUser.mockResolvedValue({ userId: row.id, email: row.email });
  return row;
}
async function create(title = "Build self-control") {
  const response = await POST(request("POST", { title, details: "Practice a pause before acting." }));
  expect(response.status).toBe(201);
  return (await response.json()).intention;
}
async function enabled(dual = false) {
  const owner = await user(dual);
  const intention = await create();
  await db.insert(notificationPreferences).values({ userId: owner.id, pushEnabled: true });
  const preferences = { ...DEFAULT_INTENTION_PREFERENCES, activeIntentionId: intention.id, remindersEnabled: true, tz: "America/New_York" };
  expect((await PREFS(request("PUT", preferences))).status).toBe(200);
  return { owner, intention, preferences };
}
function webhook(token: string, extra: Record<string, unknown> = {}, secret = "webhook-test-secret") {
  return new NextRequest("http://test.local/api/telegram/webhook", { method: "POST", headers: { "Content-Type": "application/json", "x-telegram-bot-api-secret-token": secret }, body: JSON.stringify({ message: { text: `/start ${token}`, chat: { id: 12345, type: "private" }, from: { id: 12345 }, ...extra } }) });
}
beforeEach(async () => {
  db = await getTestDb();
  await db.delete(users);
  getCurrentUser.mockReset(); sendPush.mockReset(); sendTelegram.mockReset();
  sendPush.mockResolvedValue({ delivered: true }); sendTelegram.mockResolvedValue({ delivered: true });
  vi.stubEnv("TELEGRAM_BOT_TOKEN", "123456:test-token");
  vi.stubEnv("TELEGRAM_BOT_USERNAME", "stillpoint_test_bot");
  vi.stubEnv("TELEGRAM_WEBHOOK_SECRET", "webhook-test-secret");
});
afterEach(() => vi.unstubAllEnvs());
afterAll(closeTestDb);

describe("intentions and notes", () => {
  test("all account endpoints reject unauthenticated requests", async () => {
    getCurrentUser.mockResolvedValue(null);
    const id = "11111111-1111-4111-8111-111111111111";
    expect((await GET()).status).toBe(401);
    expect((await ACTIVE()).status).toBe(401);
    expect((await POST(request("POST", { title: "Pause" }))).status).toBe(401);
    expect((await PATCH(request("PATCH", { archived: true }), context(id))).status).toBe(401);
    expect((await NOTE(request("POST", { body: "Today" }), context(id))).status).toBe(401);
    expect((await PREFS(request("PUT", DEFAULT_INTENTION_PREFERENCES))).status).toBe(401);
    expect((await CONNECT()).status).toBe(401);
    expect((await DISCONNECT()).status).toBe(401);
  });

  test("create, select, edit and note stay account-owned", async () => {
    const owner = await user();
    const intention = await create();
    expect((await PREFS(request("PUT", { ...DEFAULT_INTENTION_PREFERENCES, activeIntentionId: intention.id }))).status).toBe(200);
    expect((await PATCH(request("PATCH", { title: "Pause first" }), context(intention.id))).status).toBe(200);
    expect((await NOTE(request("POST", { body: "  A difficult morning.  " }), context(intention.id))).status).toBe(201);
    const state = await (await GET()).json();
    expect(state.selected).toMatchObject({ title: "Pause first", details: "Practice a pause before acting." });
    expect(state.notes[0].body).toBe("A difficult morning.");
    expect(state.preferences.remindersEnabled).toBe(false);
    expect(await (await ACTIVE()).json()).toMatchObject({ selected: { id: intention.id, title: "Pause first" }, useNoteInReminders: false });
    await user();
    expect((await (await GET()).json()).intentions).toEqual([]);
    expect((await PATCH(request("PATCH", { archived: true }), context(intention.id))).status).toBe(404);
    expect((await NOTE(request("POST", { body: "Foreign note" }), context(intention.id))).status).toBe(404);
    expect((await PREFS(request("PUT", { ...DEFAULT_INTENTION_PREFERENCES, activeIntentionId: intention.id }))).status).toBe(404);
    expect((await db.select().from(intentions).where(eq(intentions.id, intention.id)))[0].userId).toBe(owner.id);
  });

  test("rejects invalid content and impossible reminder settings", async () => {
    await user();
    const intention = await create();
    for (const body of [{ title: " " }, { title: "a".repeat(81) }, { title: "Pause", details: "a".repeat(2001) }]) expect((await POST(request("POST", body))).status).toBe(400);
    for (const patch of [{ tz: "Invalid/Zone" }, { morningHour: 20 }, { stopHour: 25 }, { remindersEnabled: "true" }]) {
      expect((await PREFS(request("PUT", { ...DEFAULT_INTENTION_PREFERENCES, activeIntentionId: intention.id, ...patch }))).status).toBe(400);
    }
    expect((await NOTE(request("POST", { body: " " }), context(intention.id))).status).toBe(400);
    expect((await PREFS(request("PUT", { ...DEFAULT_INTENTION_PREFERENCES, activeIntentionId: intention.id, remindersEnabled: true }))).status).toBe(400);
  });

  test("archiving the selected intention disables reminders but retains notes", async () => {
    const { intention } = await enabled();
    await NOTE(request("POST", { body: "Keep this reflection" }), context(intention.id));
    expect((await PATCH(request("PATCH", { archived: true }), context(intention.id))).status).toBe(200);
    const state = await (await GET()).json();
    expect(state.selected).toBeNull();
    expect(state.preferences.remindersEnabled).toBe(false);
    expect(state.notes[0].body).toBe("Keep this reflection");
    expect((await dispatchDueIntentionReminders(now)).delivered).toBe(0);
  });

  test("Postgres rejects cross-account selection and notes, and deletion cascades", async () => {
    const owner = await user();
    const intention = await create();
    const stranger = await user();
    await expect(db.insert(intentionPreferences).values({ userId: stranger.id, activeIntentionId: intention.id })).rejects.toThrow();
    await expect(db.insert(intentionNotes).values({ userId: stranger.id, intentionId: intention.id, body: "Forged" })).rejects.toThrow();
    await db.insert(intentionNotes).values({ userId: owner.id, intentionId: intention.id, body: "Mine" });
    await db.insert(intentionTelegramLinks).values({ userId: owner.id, chatId: "12345" });
    await db.delete(users).where(eq(users.id, owner.id));
    expect(await db.select().from(intentionNotes)).toEqual([]);
    expect(await db.select().from(intentionTelegramLinks)).toEqual([]);
  });
});

describe("hourly intention reminders", () => {
  test("concurrent cron invocations send one accepted push per local hour", async () => {
    await enabled();
    await Promise.all([dispatchDueIntentionReminders(now), dispatchDueIntentionReminders(now)]);
    expect(sendPush).toHaveBeenCalledTimes(1);
    expect(sendPush.mock.calls[0][0].body).toContain("Build self-control");
    expect(sendPush.mock.calls[0][0].body).toContain("morning sit is still waiting");
    expect(await db.select().from(notificationDispatches)).toHaveLength(1);
  });

  test("completed standard sit stops nudges, but a focus session does not", async () => {
    const { owner } = await enabled();
    const values = { userId: owner.id, dayNumber: 1, duration: 60, completed: true, clearPercent: 100, sessionDate: "2026-12-03" };
    await db.insert(sessions).values({ ...values, sessionType: "focus" });
    expect((await dispatchDueIntentionReminders(now)).delivered).toBe(1);
    await db.insert(sessions).values({ ...values, sessionType: "standard" });
    expect((await dispatchDueIntentionReminders(new Date("2026-12-03T19:00:00Z"))).delivered).toBe(0);
    expect(sendPush).toHaveBeenCalledTimes(1);
  });

  test("quiet hours, active sessions and the stop hour suppress sends without claiming", async () => {
    const { owner } = await enabled();
    await db.update(notificationPreferences).set({ quietHoursStart: "12:00", quietHoursEnd: "14:00" }).where(eq(notificationPreferences.userId, owner.id));
    expect((await dispatchDueIntentionReminders(now)).delivered).toBe(0);
    await db.update(notificationPreferences).set({ quietHoursStart: null, quietHoursEnd: null, sessionActiveUntil: new Date(now.getTime() + 60_000) }).where(eq(notificationPreferences.userId, owner.id));
    expect((await dispatchDueIntentionReminders(now)).delivered).toBe(0);
    expect((await dispatchDueIntentionReminders(new Date("2026-12-04T03:00:00Z"))).delivered).toBe(0);
    expect(await db.select().from(notificationDispatches)).toEqual([]);
  });

  test("private notes are omitted by default and used only for the selected intention after opt-in", async () => {
    const { owner, intention } = await enabled();
    await NOTE(request("POST", { body: "Private reflection" }), context(intention.id));
    const other = await create("Another goal");
    await NOTE(request("POST", { body: "Unrelated secret" }), context(other.id));
    await dispatchDueIntentionReminders(now);
    expect(sendPush.mock.calls[0][0].body).not.toContain("Private reflection");
    await db.update(intentionPreferences).set({ useNoteInReminders: true }).where(eq(intentionPreferences.userId, owner.id));
    await dispatchDueIntentionReminders(new Date("2026-12-03T19:00:00Z"));
    expect(sendPush.mock.calls[1][0].body).toContain("Private reflection");
    expect(sendPush.mock.calls[1][0].body).not.toContain("Unrelated secret");
  });

  test("a failed Telegram channel retries without duplicating an accepted push", async () => {
    const { owner } = await enabled();
    await db.insert(intentionTelegramLinks).values({ userId: owner.id, chatId: "12345" });
    sendTelegram.mockResolvedValueOnce({ delivered: false }).mockResolvedValue({ delivered: true });
    expect(await dispatchDueIntentionReminders(now)).toMatchObject({ delivered: 1, failed: 1 });
    expect(await dispatchDueIntentionReminders(now)).toMatchObject({ delivered: 1, failed: 0 });
    expect(sendPush).toHaveBeenCalledTimes(1);
    expect(sendTelegram).toHaveBeenCalledTimes(2);
    expect(await db.select().from(notificationDispatches)).toHaveLength(2);
  });

  test("a combined sit credits both tracks and stops evening nudges", async () => {
    const { owner } = await enabled(true);
    await db.insert(sessions).values({ userId: owner.id, dayNumber: 1, duration: 120, completed: true, clearPercent: 100, sessionDate: "2026-12-03", combined: true });
    expect((await dispatchDueIntentionReminders(new Date("2026-12-04T01:00:00Z"))).delivered).toBe(0);
  });
});

describe("verified Telegram linking", () => {
  test("requires the webhook secret and consumes a private-chat token once", async () => {
    const owner = await user();
    const link = await (await CONNECT()).json();
    const token = new URL(link.url).searchParams.get("start")!;
    const [stored] = await db.select().from(intentionTelegramLinks);
    expect(stored.pendingTokenHash).toBe(hashTelegramLink(token));
    expect(stored.pendingTokenHash).not.toBe(token);
    expect((await WEBHOOK(webhook(token, {}, "wrong-secret"))).status).toBe(401);
    await WEBHOOK(webhook(token, { chat: { id: 12345, type: "group" } }));
    expect((await db.select().from(intentionTelegramLinks))[0].chatId).toBeNull();
    expect((await WEBHOOK(webhook(token))).status).toBe(200);
    expect((await db.select().from(intentionTelegramLinks))[0]).toMatchObject({ userId: owner.id, chatId: "12345", pendingTokenHash: null });
    await WEBHOOK(webhook(token));
    expect(sendTelegram).toHaveBeenCalledTimes(1);
    expect((await (await GET()).json()).preferences.remindersEnabled).toBe(false);
    await DISCONNECT();
    expect(await db.select().from(intentionTelegramLinks)).toEqual([]);
  });

  test("expired tokens cannot link a chat", async () => {
    await user();
    const link = await (await CONNECT()).json();
    const token = new URL(link.url).searchParams.get("start")!;
    await db.update(intentionTelegramLinks).set({ expiresAt: new Date(Date.now() - 1000) });
    await WEBHOOK(webhook(token));
    expect((await db.select().from(intentionTelegramLinks))[0].chatId).toBeNull();
    expect(sendTelegram).not.toHaveBeenCalled();
  });

  test("disconnecting the last delivery channel disables reminders", async () => {
    const owner = await user();
    const intention = await create();
    await db.insert(intentionTelegramLinks).values({ userId: owner.id, chatId: "12345" });
    expect((await PREFS(request("PUT", { ...DEFAULT_INTENTION_PREFERENCES, activeIntentionId: intention.id, remindersEnabled: true }))).status).toBe(200);
    await DISCONNECT();
    expect((await (await GET()).json()).preferences.remindersEnabled).toBe(false);
  });

  test("a verified new link transfers a private chat without sharing it between accounts", async () => {
    const old = await user();
    await db.insert(intentionTelegramLinks).values({ userId: old.id, chatId: "12345" });
    const next = await user();
    const link = await (await CONNECT()).json();
    await WEBHOOK(webhook(new URL(link.url).searchParams.get("start")!));
    const links = await db.select().from(intentionTelegramLinks);
    expect(links).toHaveLength(1);
    expect(links[0]).toMatchObject({ userId: next.id, chatId: "12345" });
  });
});

test("intention migration creates its tables and is replayable", async () => {
  const client = new PGlite();
  try {
    await client.exec("CREATE TABLE users (id uuid PRIMARY KEY)");
    const migration = await readFile("drizzle/intentions_1219_incremental.sql", "utf8");
    await client.exec(migration);
    await client.exec(migration);
    expect((await client.query("SELECT tablename FROM pg_tables WHERE tablename LIKE 'intention%'")).rows).toHaveLength(4);
  } finally { await client.close(); }
});
