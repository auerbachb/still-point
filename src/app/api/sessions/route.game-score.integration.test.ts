/**
 * #1192: POST /api/sessions stores a focus game's hit count on `gameScore` and
 * GET returns it. The column is read only for a focus session whose category is
 * `game`, the way `breathCount` is read only for breath. Zero is a score.
 * Missing or non-finite values, and any other session, store null rather than
 * rejecting the save.
 */
import { NextRequest } from "next/server";
import { afterAll, beforeEach, describe, expect, test, vi } from "vitest";
import { eq } from "drizzle-orm";
import { sessions, users } from "@/db/schema";
import { closeTestDb, getTestDb, type TestDb } from "@/lib/testing/pgliteTestDb";

const { getCurrentUser } = vi.hoisted(() => ({ getCurrentUser: vi.fn() }));

vi.mock("@/lib/auth", () => ({ getCurrentUser }));
vi.mock("@/db", async () => ({ db: await getTestDb() }));

import { GET, POST } from "./route";

let db: TestDb;
let seq = 0;

function sessionRequest(body: Record<string, unknown>): NextRequest {
  return new NextRequest("http://test.local/api/sessions", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

function gameBody(overrides: Record<string, unknown> = {}) {
  return {
    dayNumber: 1,
    duration: 300,
    actualTime: 300,
    clearPercent: 0,
    thoughtCount: 0,
    mindStateLog: [],
    sessionDate: "2026-10-27",
    completed: true,
    sessionType: "focus",
    focusCategory: "game",
    ...overrides,
  };
}

async function makeUser() {
  seq += 1;
  const [user] = await db
    .insert(users)
    .values({ email: `game1192-${seq}@test.local`, username: `game1192_${seq}` })
    .returning();
  getCurrentUser.mockResolvedValue({ userId: user!.id, email: user!.email });
  return user!;
}

afterAll(async () => {
  await closeTestDb();
});

beforeEach(async () => {
  db = await getTestDb();
});

describe("POST /api/sessions — gameScore write path (#1192)", () => {
  test("persists a finite hit count for a focus game", async () => {
    const user = await makeUser();

    const res = await POST(sessionRequest(gameBody({ gameScore: 12 })));
    expect(res.status).toBe(200);
    expect((await res.json()).session.gameScore).toBe(12);

    const [row] = await db.select().from(sessions).where(eq(sessions.userId, user.id));
    expect(row!.gameScore).toBe(12);
    expect(row!.focusCategory).toBe("game");
  });

  test("stores zero as a score, and a missing score as null", async () => {
    const user = await makeUser();

    expect((await POST(sessionRequest(gameBody({ gameScore: 0 })))).status).toBe(200);
    expect((await POST(sessionRequest(gameBody()))).status).toBe(200);

    const rows = await db.select().from(sessions).where(eq(sessions.userId, user.id));
    expect(rows.map(row => row.gameScore).sort((a, b) => (a ?? -1) - (b ?? -1))).toEqual([null, 0]);
  });

  test("clamps a negative score to zero, and floors and caps a fractional one", async () => {
    const user = await makeUser();

    expect((await POST(sessionRequest(gameBody({ gameScore: -4.2 })))).status).toBe(200);
    expect((await POST(sessionRequest(gameBody({ gameScore: 2_147_483_647.9 })))).status).toBe(200);

    const rows = await db.select().from(sessions).where(eq(sessions.userId, user.id));
    expect(rows.map(row => row.gameScore).sort((a, b) => (a ?? 0) - (b ?? 0))).toEqual([
      0,
      2_147_483_647,
    ]);
  });

  test("a score that is not a finite number stores null and still saves the game", async () => {
    const user = await makeUser();

    // JSON has no NaN. A string or null is what a drifted client can actually send.
    for (const gameScore of ["12", null]) {
      const res = await POST(sessionRequest(gameBody({ gameScore })));
      expect(res.status).toBe(200);
    }

    const rows = await db.select().from(sessions).where(eq(sessions.userId, user.id));
    expect(rows).toHaveLength(2);
    expect(rows.every(row => row.gameScore === null)).toBe(true);
  });

  test("ignores a score on every session that is not a focus game", async () => {
    const user = await makeUser();

    for (const body of [
      gameBody({ focusCategory: "reading", gameScore: 9 }),
      gameBody({ focusCategory: null, gameScore: 9 }),
      gameBody({ sessionType: "breath", focusCategory: "game", gameScore: 9 }),
      gameBody({ sessionType: "standard", focusCategory: "game", gameScore: 9, clearPercent: 80 }),
    ]) {
      const res = await POST(sessionRequest(body));
      expect(res.status).toBe(200);
      expect((await res.json()).session.gameScore).toBeNull();
    }

    const rows = await db.select().from(sessions).where(eq(sessions.userId, user.id));
    expect(rows).toHaveLength(4);
    expect(rows.every(row => row.gameScore === null)).toBe(true);
  });
});

describe("GET /api/sessions — gameScore (#1192)", () => {
  test("returns the hit count, and null for a game saved without one", async () => {
    await makeUser();

    expect((await POST(sessionRequest(gameBody({ gameScore: 4 })))).status).toBe(200);
    expect((await POST(sessionRequest(gameBody({ dayNumber: 2, gameScore: 0 })))).status).toBe(200);
    expect((await POST(sessionRequest(gameBody({ focusCategory: "listening", gameScore: 4 })))).status).toBe(200);

    const res = await GET(new NextRequest("http://test.local/api/sessions?today=2026-10-27"));
    expect(res.status).toBe(200);
    const { sessions: list } = await res.json();
    const scores = list
      .map((row: { focusCategory: string | null; gameScore: number | null }) => [row.focusCategory, row.gameScore])
      .sort((a: unknown[], b: unknown[]) => String(a).localeCompare(String(b)));
    expect(scores).toEqual([
      ["game", 0],
      ["game", 4],
      ["listening", null],
    ]);
  });
});
