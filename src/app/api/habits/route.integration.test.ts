import { NextRequest } from "next/server";
import { afterAll, beforeEach, describe, expect, test, vi } from "vitest";
import { eq } from "drizzle-orm";
import { habits, habitCompletions, users } from "@/db/schema";
import { closeTestDb, getTestDb, type TestDb } from "@/lib/testing/pgliteTestDb";
import { readFile } from "node:fs/promises";
import { PGlite } from "@electric-sql/pglite";

const { getCurrentUser } = vi.hoisted(() => ({ getCurrentUser: vi.fn() }));
vi.mock("@/lib/auth", () => ({ getCurrentUser }));
vi.mock("@/db", async () => ({ db: await getTestDb() }));
import { GET, POST } from "./route";
import { PATCH } from "./[id]/route";
import { PUT } from "./[id]/completions/route";

let db: TestDb;
let seq = 0;
function request(method: string, body?: unknown, query = "") {
  return new NextRequest(`http://test.local/api/habits${query}`, { method, ...(body === undefined ? {} : { body: JSON.stringify(body), headers: { "Content-Type": "application/json" } }) });
}
function context(id: string) { return { params: Promise.resolve({ id }) }; }
async function user() {
  seq++;
  const [row] = await db.insert(users).values({ email: `habits-${seq}@test.local`, username: `habits_${seq}` }).returning();
  getCurrentUser.mockResolvedValue({ userId: row.id, email: row.email });
  return row;
}
async function create(name = "Read") {
  const response = await POST(request("POST", { name, color: "#40d988" }));
  expect(response.status).toBe(201);
  return (await response.json()).habit;
}
beforeEach(async () => { db = await getTestDb(); getCurrentUser.mockReset(); });
afterAll(closeTestDb);

describe("account-owned habits", () => {
  test("all operations require authentication", async () => {
    getCurrentUser.mockResolvedValue(null);
    const id = "11111111-1111-4111-8111-111111111111";
    expect((await GET(request("GET"))).status).toBe(401);
    expect((await POST(request("POST", { name: "Read" }))).status).toBe(401);
    expect((await PATCH(request("PATCH", { archived: true }), context(id))).status).toBe(401);
    expect((await PUT(request("PUT", { date: "2026-12-03", completed: true }), context(id))).status).toBe(401);
  });

  test("create/list trim names, reject invalid input and ignore forged ownership", async () => {
    const owner = await user();
    for (const body of [{ name: " " }, { name: "x".repeat(101) }, { name: "Read", color: "red;display:none" }, { name: 7 }]) {
      expect((await POST(request("POST", body))).status).toBe(400);
    }
    const response = await POST(request("POST", { name: "  Read  ", userId: "11111111-1111-4111-8111-111111111111" }));
    expect(response.status).toBe(201);
    const habit = (await response.json()).habit;
    expect(habit).toMatchObject({ name: "Read", userId: owner.id, color: "#40d988" });
    expect((await (await GET(request("GET", undefined, "?end=2026-12-03"))).json()).habits).toHaveLength(1);
    const malformed = new NextRequest("http://test.local/api/habits", { method: "POST", body: "{" });
    expect((await POST(malformed)).status).toBe(400);
  });

  test("one user cannot read, rename, archive or mark another user's habit", async () => {
    await user();
    const habit = await create();
    await user();
    expect((await (await GET(request("GET"))).json()).habits).toEqual([]);
    expect((await PATCH(request("PATCH", { name: "Stolen" }), context(habit.id))).status).toBe(404);
    expect((await PATCH(request("PATCH", { archived: true }), context(habit.id))).status).toBe(404);
    expect((await PUT(request("PUT", { date: "2026-12-03", completed: true }), context(habit.id))).status).toBe(404);
    expect((await db.select().from(habits).where(eq(habits.id, habit.id)))[0].name).toBe("Read");
  });

  test("repeated set and unset requests are idempotent", async () => {
    await user();
    const habit = await create();
    for (let i = 0; i < 2; i++) expect((await PUT(request("PUT", { date: "2026-12-03", completed: true }), context(habit.id))).status).toBe(200);
    expect(await db.select().from(habitCompletions).where(eq(habitCompletions.habitId, habit.id))).toHaveLength(1);
    for (let i = 0; i < 2; i++) expect((await PUT(request("PUT", { date: "2026-12-03", completed: false }), context(habit.id))).status).toBe(200);
    expect(await db.select().from(habitCompletions).where(eq(habitCompletions.habitId, habit.id))).toHaveLength(0);
  });

  test("invalid dates and non-boolean completion states are rejected", async () => {
    await user();
    const habit = await create();
    for (const body of [{ date: "2026-02-30", completed: true }, { date: "2026-12-03", completed: "false" }, { date: "yesterday", completed: true }]) {
      expect((await PUT(request("PUT", body), context(habit.id))).status).toBe(400);
    }
    expect((await GET(request("GET", undefined, "?end=2026-02-30"))).status).toBe(400);
    expect((await PATCH(request("PATCH", { name: "Read" }), context("bad-id"))).status).toBe(400);
  });

  test("GET bounds completions to the requested 35 calendar days", async () => {
    await user();
    const habit = await create();
    for (const date of ["2026-10-29", "2026-10-30", "2026-12-03", "2026-12-04"]) {
      await PUT(request("PUT", { date, completed: true }), context(habit.id));
    }
    const data = await (await GET(request("GET", undefined, "?end=2026-12-03"))).json();
    expect(data.completions.map((c: { completionDate: string }) => c.completionDate).sort()).toEqual(["2026-10-30", "2026-12-03"]);
  });

  test("rename and archive preserve existing marks, but archived habits cannot be marked", async () => {
    await user();
    const habit = await create();
    await PUT(request("PUT", { date: "2026-12-03", completed: true }), context(habit.id));
    expect((await PATCH(request("PATCH", { name: "Books", color: "#AABBCC" }), context(habit.id))).status).toBe(200);
    expect((await db.select().from(habits).where(eq(habits.id, habit.id)))[0]).toMatchObject({ name: "Books", color: "#aabbcc" });
    await PATCH(request("PATCH", { archived: true }), context(habit.id));
    expect((await (await GET(request("GET"))).json()).habits).toEqual([]);
    expect((await PUT(request("PUT", { date: "2026-12-03", completed: false }), context(habit.id))).status).toBe(404);
    expect(await db.select().from(habitCompletions).where(eq(habitCompletions.habitId, habit.id))).toHaveLength(1);
  });

  test("Postgres enforces completion ownership and account deletion cascades", async () => {
    const owner = await user();
    const habit = await create();
    const stranger = await user();
    await expect(db.insert(habitCompletions).values({ habitId: habit.id, userId: stranger.id, completionDate: "2026-12-03" })).rejects.toThrow();
    await db.insert(habitCompletions).values({ habitId: habit.id, userId: owner.id, completionDate: "2026-12-03" });
    await db.delete(users).where(eq(users.id, owner.id));
    expect(await db.select().from(habits).where(eq(habits.id, habit.id))).toHaveLength(0);
    expect(await db.select().from(habitCompletions).where(eq(habitCompletions.habitId, habit.id))).toHaveLength(0);
  });

  test("the deploy migration can be replayed against an existing schema", async () => {
    const migration = await readFile("drizzle/habits_86_incremental.sql", "utf8");
    const client = new PGlite();
    try {
      await client.exec("CREATE TABLE users (id uuid PRIMARY KEY)");
      await client.exec(migration);
      await client.exec(migration);
      const result = await client.query("SELECT tablename FROM pg_tables WHERE tablename IN ('habits', 'habit_completions')");
      expect(result.rows).toHaveLength(2);
    } finally { await client.close(); }
  });
});
