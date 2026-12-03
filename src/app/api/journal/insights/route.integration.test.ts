import { NextRequest } from "next/server";
import { afterAll, afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { eq } from "drizzle-orm";
import { PGlite } from "@electric-sql/pglite";
import { readFile } from "node:fs/promises";
import { journalInsightUsage, sessions, thoughts, users } from "@/db/schema";
import { getTestDb, closeTestDb, type TestDb } from "@/lib/testing/pgliteTestDb";
const { getCurrentUser, generate } = vi.hoisted(() => ({ getCurrentUser: vi.fn(), generate: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({ getCurrentUser }));
vi.mock("@/db", async () => ({ db: await getTestDb() }));
vi.mock("@/lib/journal-ai-provider", async original => ({ ...await original<typeof import("@/lib/journal-ai-provider")>(), generateJournalInsight: generate }));
import { GET, POST } from "./route";
let db: TestDb;
let seq = 0;
let owner: typeof users.$inferSelect;
let note: typeof thoughts.$inferSelect;
const insight = { summary: "Planning appears.", themes: [{ title: "Planning", observation: "Plans recur in the selected notes.", noteRefs: [1] }], reflectionQuestion: "What do you notice?" };
const request = (ids: string[], extras: object = {}) => new NextRequest("http://test.local/api/journal/insights", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ thoughtIds: ids, consent: true, provider: "gemini", ...extras }) });
async function user() {
  seq++;
  return (await db.insert(users).values({ email: `insights-${seq}@test.local`, username: `insights_${seq}` }).returning())[0];
}
async function createNote(userId: string, text = "My private planning note", dayNumber = 2) {
  const [session] = await db.insert(sessions).values({ userId, dayNumber, duration: 60, completed: true, clearPercent: 100, sessionDate: new Date().toISOString().slice(0, 10) }).returning();
  return (await db.insert(thoughts).values({ userId, sessionId: session.id, dayNumber, timeInSession: -1, text }).returning())[0];
}
beforeEach(async () => {
  db = await getTestDb(); await db.delete(users);
  owner = await user(); note = await createNote(owner.id);
  getCurrentUser.mockReset(); getCurrentUser.mockResolvedValue({ userId: owner.id, email: owner.email });
  generate.mockReset(); generate.mockResolvedValue(insight);
  vi.stubEnv("JOURNAL_AI_PROVIDER", "gemini"); vi.stubEnv("JOURNAL_AI_MODEL", "test-model"); vi.stubEnv("JOURNAL_AI_API_KEY", "private-key");
});
afterEach(() => vi.unstubAllEnvs());
afterAll(closeTestDb);

describe("journal insights account and consent boundaries", () => {
  test("both endpoints require authentication and do not call a provider", async () => {
    getCurrentUser.mockResolvedValue(null);
    expect((await GET()).status).toBe(401);
    expect((await POST(request([note.id]))).status).toBe(401);
    expect(generate).not.toHaveBeenCalled();
  });
  test("unconfigured deployments hide the feature without spending attempts", async () => {
    vi.stubEnv("JOURNAL_AI_API_KEY", "");
    expect(await (await GET()).json()).toEqual({ configured: false });
    expect((await POST(request([note.id]))).status).toBe(503);
    expect(await db.select().from(journalInsightUsage)).toEqual([]);
  });
  test("missing consent and a changed provider prevent all outbound work", async () => {
    expect((await POST(request([note.id], { consent: false }))).status).toBe(400);
    expect((await POST(request([note.id], { provider: "openai" }))).status).toBe(409);
    expect(generate).not.toHaveBeenCalled();
    expect(await db.select().from(journalInsightUsage)).toEqual([]);
  });
  test("mixed-owner and missing selections are rejected whole, not partially analyzed", async () => {
    const other = await user(); const foreign = await createNote(other.id, "Other person's private text");
    expect((await POST(request([note.id, foreign.id]))).status).toBe(404);
    expect((await POST(request(["00000000-0000-4000-8000-000000000001"])) ).status).toBe(404);
    expect(generate).not.toHaveBeenCalled();
    expect(await db.select().from(journalInsightUsage)).toEqual([]);
  });
  test("sends only selected notes in the consented order and returns no private metadata", async () => {
    const second = await createNote(owner.id, "A second selected note", 3);
    await createNote(owner.id, "An unselected private note", 1);
    const response = await POST(request([second.id, note.id]));
    expect(response.status).toBe(200);
    expect(response.headers.get("cache-control")).toBe("no-store");
    const data = await response.json();
    expect(data).toMatchObject({ insight, provider: "gemini", thoughtIds: [second.id, note.id], remaining: 2 });
    expect(JSON.stringify(data)).not.toContain(owner.email);
    expect(generate.mock.calls[0][1].map((item: { id: string }) => item.id)).toEqual([second.id, note.id]);
    expect(generate.mock.calls[0][1]).toHaveLength(2);
  });
  test("rejects oversized and empty note content without consuming quota", async () => {
    const large = await Promise.all(Array.from({ length: 17 }, () => createNote(owner.id, "a".repeat(1000))));
    expect((await POST(request(large.map(item => item.id)))).status).toBe(400);
    const blank = await createNote(owner.id, " ");
    expect((await POST(request([blank.id]))).status).toBe(400);
    expect(generate).not.toHaveBeenCalled();
    expect(await db.select().from(journalInsightUsage)).toEqual([]);
  });
});

describe("bounded provider usage", () => {
  test("five concurrent requests allow exactly three provider attempts", async () => {
    const responses = await Promise.all(Array.from({ length: 5 }, () => POST(request([note.id]))));
    expect(responses.map(item => item.status).sort()).toEqual([200, 200, 200, 429, 429]);
    expect(generate).toHaveBeenCalledTimes(3);
    expect((await db.select().from(journalInsightUsage))[0].attempts).toBe(3);
    expect(await (await GET()).json()).toMatchObject({ configured: true, provider: "gemini", providerLabel: "Google Gemini", remaining: 0 });
  });
  test("provider failures count and expose neither content nor credentials", async () => {
    generate.mockResolvedValue(null);
    const response = await POST(request([note.id]));
    expect(response.status).toBe(502);
    const data = await response.json();
    expect(data.remaining).toBe(2);
    expect(JSON.stringify(data)).not.toContain(note.text);
    expect(JSON.stringify(data)).not.toContain("private-key");
    expect((await db.select().from(journalInsightUsage))[0].attempts).toBe(1);
  });
  test("yesterday's quota does not reduce today's allowance and deletion cascades", async () => {
    const yesterday = new Date(); yesterday.setUTCDate(yesterday.getUTCDate() - 1);
    await db.insert(journalInsightUsage).values({ userId: owner.id, usageDate: yesterday.toISOString().slice(0, 10), attempts: 3 });
    expect(await (await GET()).json()).toMatchObject({ remaining: 3 });
    expect((await POST(request([note.id]))).status).toBe(200);
    expect(await db.select().from(journalInsightUsage)).toHaveLength(2);
    await db.delete(users).where(eq(users.id, owner.id));
    expect(await db.select().from(journalInsightUsage)).toEqual([]);
  });
  test("fresh migration is replayable and enforces its spend bound", async () => {
    const client = new PGlite();
    try {
      await client.exec("CREATE TABLE users (id uuid PRIMARY KEY)");
      const migration = await readFile("drizzle/journal_insights_112_incremental.sql", "utf8");
      await client.exec(migration); await client.exec(migration);
      await client.exec("INSERT INTO users VALUES ('11111111-1111-4111-8111-111111111111')");
      await expect(client.exec("INSERT INTO journal_insight_usage VALUES ('11111111-1111-4111-8111-111111111111','2026-12-03',4)")).rejects.toThrow();
      await client.exec("INSERT INTO journal_insight_usage VALUES ('11111111-1111-4111-8111-111111111111','2026-12-03',3)");
      await client.exec("DELETE FROM users");
      expect((await client.query("SELECT * FROM journal_insight_usage")).rows).toEqual([]);
    } finally { await client.close(); }
  });
});
