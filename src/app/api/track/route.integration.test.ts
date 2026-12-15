/**
 * Issue #240 — dual-track opt-in route. Enabling a second daily track is only
 * allowed once the primary track has passed the 10-minute mark
 * (`currentDay > FORK_DAY`); the flag flip is idempotent. Route-level tests
 * against a real in-process Postgres.
 */
import { afterAll, beforeEach, describe, expect, test, vi } from "vitest";
import { eq } from "drizzle-orm";
import { users } from "@/db/schema";
import { FORK_DAY } from "@/lib/constants";
import { closeTestDb, getTestDb, type TestDb } from "@/lib/testing/pgliteTestDb";

const { getCurrentUser } = vi.hoisted(() => ({ getCurrentUser: vi.fn() }));

vi.mock("@/lib/auth", () => ({ getCurrentUser }));
vi.mock("@/db", async () => ({ db: await getTestDb() }));

import { POST } from "./route";

let db: TestDb;
let seq = 0;

function makeUser(overrides: Partial<typeof users.$inferInsert> = {}) {
  seq += 1;
  return db
    .insert(users)
    .values({ email: `track240-${seq}@test.local`, username: `track240_${seq}`, ...overrides })
    .returning()
    .then((rows) => rows[0]!);
}

afterAll(async () => {
  await closeTestDb();
});

beforeEach(async () => {
  db = await getTestDb();
});

describe("POST /api/track — enable dual track (#240)", () => {
  test("enables the second track once past the 10-minute mark", async () => {
    const user = await makeUser({ currentDay: FORK_DAY + 1, dualTrackEnabled: false });
    getCurrentUser.mockResolvedValue({ userId: user.id, email: user.email });

    const res = await POST();
    expect(res.status).toBe(200);
    const { user: returned } = await res.json();
    expect(returned.dualTrackEnabled).toBe(true);
    expect(returned.secondTrackDay).toBe(1);

    const [row] = await db.select().from(users).where(eq(users.id, user.id));
    expect(row!.dualTrackEnabled).toBe(true);
  });

  test("rejects enabling before the 10-minute mark", async () => {
    const user = await makeUser({ currentDay: FORK_DAY, dualTrackEnabled: false });
    getCurrentUser.mockResolvedValue({ userId: user.id, email: user.email });

    const res = await POST();
    expect(res.status).toBe(409);

    const [row] = await db.select().from(users).where(eq(users.id, user.id));
    expect(row!.dualTrackEnabled).toBe(false);
  });

  test("is idempotent for an already-enabled account", async () => {
    const user = await makeUser({ currentDay: FORK_DAY + 5, dualTrackEnabled: true, secondTrackDay: 4 });
    getCurrentUser.mockResolvedValue({ userId: user.id, email: user.email });

    const res = await POST();
    expect(res.status).toBe(200);
    const { user: returned } = await res.json();
    expect(returned.dualTrackEnabled).toBe(true);
    expect(returned.secondTrackDay).toBe(4);
  });

  test("returns focusActivityDay on both the enable and the already-enabled path (#835)", async () => {
    const user = await makeUser({ currentDay: FORK_DAY + 1, dualTrackEnabled: false, focusActivityDay: 6 });
    getCurrentUser.mockResolvedValue({ userId: user.id, email: user.email });

    const enabled = await POST();
    expect(enabled.status).toBe(200);
    expect((await enabled.json()).user.focusActivityDay).toBe(6);

    const again = await POST();
    expect(again.status).toBe(200);
    expect((await again.json()).user.focusActivityDay).toBe(6);
  });

  test("preserves ambient sound and recovery on opt-in and retry (#754)", async () => {
    const state = {
      ambientSoundEnabled: true,
      recoveryTargetDay: FORK_DAY + 1,
      recoveryCurrentStep: 2,
      recoveryTotalSteps: 5,
    };
    const user = await makeUser({ currentDay: FORK_DAY + 1, dualTrackEnabled: false, ...state });
    getCurrentUser.mockResolvedValue({ userId: user.id, email: user.email });

    for (let attempt = 0; attempt < 2; attempt++) {
      const res = await POST();
      expect(res.status).toBe(200);
      // iOS decodes the entire returned identity and caches it for an offline launch.
      expect((await res.json()).user).toMatchObject({ ...state, dualTrackEnabled: true });
    }
    const [saved] = await db.select().from(users).where(eq(users.id, user.id));
    expect(saved).toMatchObject({ ...state, dualTrackEnabled: true });
  });

  test("401 when unauthenticated", async () => {
    getCurrentUser.mockResolvedValue(null);
    const res = await POST();
    expect(res.status).toBe(401);
  });
});
