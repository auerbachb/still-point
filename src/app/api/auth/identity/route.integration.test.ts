import { afterAll, beforeEach, expect, test, vi } from "vitest";
import { eq } from "drizzle-orm";
import { sessions, users } from "@/db/schema";
import { closeTestDb, getTestDb } from "@/lib/testing/pgliteTestDb";
const { getCurrentUser } = vi.hoisted(() => ({ getCurrentUser: vi.fn() }));
vi.mock("@/lib/auth", () => ({ getCurrentUser }));
vi.mock("@/db", async () => ({ db: await getTestDb() }));
import { GET } from "./route";
beforeEach(async () => { await (await getTestDb()).delete(users); getCurrentUser.mockReset(); });
afterAll(closeTestDb);

test("requires credentials and an existing account", async () => {
  getCurrentUser.mockResolvedValue(null);
  expect((await GET()).status).toBe(401);
  getCurrentUser.mockResolvedValue({ userId: "11111111-1111-4111-8111-111111111111", email: "missing@example.test" });
  expect((await GET()).status).toBe(401);
});

test("returns only the authenticated ID without mutating practice-day recovery", async () => {
  const db = await getTestDb();
  const [user] = await db.insert(users).values({ email: "identity@example.test", username: "identity_owner", currentDay: 20 }).returning();
  const oldDate = new Date(); oldDate.setUTCDate(oldDate.getUTCDate() - 4);
  await db.insert(sessions).values({ userId: user.id, dayNumber: 19, duration: 240, completed: true, clearPercent: 100, sessionDate: oldDate.toISOString().slice(0, 10) });
  getCurrentUser.mockResolvedValue({ userId: user.id, email: user.email });
  const response = await GET();
  expect(response.status).toBe(200);
  expect(response.headers.get("cache-control")).toBe("no-store");
  expect(await response.json()).toEqual({ userId: user.id });
  expect((await db.select().from(users).where(eq(users.id, user.id)))[0]).toEqual(user);
});
