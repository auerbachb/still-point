import { afterAll, expect, test, vi } from "vitest";
import { notificationPreferences, users } from "@/db/schema";
import { closeTestDb, getTestDb } from "@/lib/testing/pgliteTestDb";
import { applyKeyedSessionState } from "./session-holds";
import { isUserSessionActive } from "./session-active";

vi.mock("@/db", async () => ({ db: await getTestDb() }));
afterAll(closeTestDb);

test("a locked timer survives missed heartbeats and overlapping sits, then expires or releases", async () => {
  const db = await getTestDb();
  const [user] = await db.insert(users).values({ email: "sit@test.local", username: "test_sit" }).returning();
  await db.insert(notificationPreferences).values({ userId: user.id });
  const at = (seconds: number) => new Date(Date.UTC(2026, 11, 15, 12, 0, seconds));
  const report = (sessionKey: string, seconds: number, active: boolean, remainingSeconds?: number) =>
    applyKeyedSessionState({
      userId: user.id, suppressDuringSession: true, sessionKey, now: at(seconds), active, remainingSeconds,
    });
  await report("phone", 0, true, 300);
  await report("other", 15, true);
  expect(await isUserSessionActive(user.id, at(240))).toBe(true);
  expect(await isUserSessionActive(user.id, at(300))).toBe(false);
  await report("phone", 310, true, 600);
  await report("other", 315, true);
  await report("other", 320, false);
  expect(await isUserSessionActive(user.id, at(600))).toBe(true);
  await report("phone", 601, false);
  expect(await isUserSessionActive(user.id, at(602))).toBe(false);
  await report("phone", 700, true, 86400);
  expect(await isUserSessionActive(user.id, at(4300))).toBe(false);
  await report("phone", 720, true); // Pause returns to ordinary heartbeat expiry.
  expect(await isUserSessionActive(user.id, at(900))).toBe(false);
});
