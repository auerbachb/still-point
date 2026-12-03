import type { Page } from "@playwright/test";
import { test, expect, type MockApiState } from "../fixtures/auth.fixture";
import { expectNoHorizontalOverflow, tap } from "../utils/mobile-helpers";

// #1198 / #900: the web focus timer (#836, #837) at 375px, from the DOM and the
// requests the page sends. By-ear items (no tick, completion cue) and "the
// screen stays awake" on a real device stay on Issue #900; the wake lock
// request itself is asserted by the #725 specs.
//
// The auth fixture's stand-in API predates the focus timer, so the specs here
// layer a focus-aware answer for `POST /api/sessions` on top of it: it stores
// the focus row with its category and steps the user's `focusActivityDay` once
// per completed session, as the real route does (#835). It does NOT model the
// server's idempotency on a repeated client session id.

const PHONE = { width: 375, height: 667 };

/** Date.now runs ahead of the wall clock by `window.__skewMs`, and stands still
 *  at `window.__freezeAt` once that is set, so a spec can run a 60-second goal
 *  to zero in a moment, or end a session in under a second, deterministically. */
const CONTROLLABLE_NOW = `
(() => {
  const realNow = Date.now.bind(Date);
  window.__skewMs = 0;
  window.__freezeAt = null;
  Date.now = () => (window.__freezeAt ?? realNow()) + window.__skewMs;
})();
`;

type FocusRow = {
  id: string;
  dayNumber: number;
  sessionType: "focus";
  focusCategory: string | null;
  duration: number;
  completed: boolean;
  actualTime: number;
  clearPercent: number;
  thoughtCount: number;
  mindStateLog: [];
  sessionDate: string;
};

function focusDay(state: MockApiState): number {
  return (state.user as unknown as { focusActivityDay: number }).focusActivityDay;
}

/** Layer the focus-aware `POST /api/sessions` over the auth fixture's handler. */
async function installFocusSessionRoute(page: Page, state: MockApiState, offline?: { value: boolean }) {
  await page.route("**/api/sessions", async (route) => {
    const request = route.request();
    if (request.method() !== "POST") return route.fallback();
    const body = request.postDataJSON() as Partial<FocusRow> & { sessionType?: string };
    if (body.sessionType !== "focus") return route.fallback();
    if (offline?.value) return route.abort("internetdisconnected");
    const row: FocusRow = {
      id: `session-${state.ids.session++}`,
      dayNumber: Number(body.dayNumber),
      sessionType: "focus",
      focusCategory: body.focusCategory ?? null,
      duration: Number(body.duration),
      completed: Boolean(body.completed),
      actualTime: Number(body.actualTime),
      clearPercent: 0,
      thoughtCount: 0,
      mindStateLog: [],
      sessionDate: String(body.sessionDate),
    };
    (state.sessions as unknown[]).push(row);
    if (row.completed) {
      Object.assign(state.user, { focusActivityDay: focusDay(state) + 1 });
    }
    return route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({ session: row }),
    });
  });
}

function focusButton(page: Page, goal: string) {
  return page.getByRole("button", { name: new RegExp(`^focus activity\\s*·\\s*${goal}$`, "i") });
}

/** Sign up, then give the account its focus day and reload so Home reads it:
 *  the fixture's sign-up builds a fresh user that has no focus counter yet. */
async function signInOnFocusDay(
  page: Page,
  ensureLoggedIn: () => Promise<unknown>,
  state: MockApiState,
  day: number,
) {
  await ensureLoggedIn();
  Object.assign(state.user, { focusActivityDay: day });
  await page.reload();
  await expect(page.getByRole("button", { name: "Begin", exact: true })).toBeVisible();
}

async function openTimer(page: Page, goal: string) {
  await tap(focusButton(page, goal));
  await tap(page.getByTestId("focus-activity-option-reading"));
  await expect(page.getByTestId("focus-remaining")).toBeVisible();
}

function focusRows(state: MockApiState): FocusRow[] {
  return (state.sessions as unknown[]).filter(
    (s): s is FocusRow => (s as { sessionType?: string }).sessionType === "focus",
  );
}

/** Whether the stand-in link is down. `context.setOffline` alone does not stop
 *  a `page.route` handler answering, so a down link also aborts the focus save. */
const link = { value: false };

test.describe("focus timer on web at 375px (#900)", () => {
  test.beforeEach(async ({ page, mockApiState }) => {
    await page.setViewportSize(PHONE);
    await page.addInitScript(CONTROLLABLE_NOW);
    link.value = false;
    await installFocusSessionRoute(page, mockApiState, link);
  });

  test("a 1-minute goal runs to zero, saves as completed and steps Home to 2 minutes", async ({
    page,
    ensureLoggedIn,
    mockApiState,
  }) => {
    await signInOnFocusDay(page, ensureLoggedIn, mockApiState, 1);
    await expect(focusButton(page, "1 min")).toBeVisible();

    await tap(focusButton(page, "1 min"));
    await expect(page.getByTestId("focus-category-goal")).toContainText("1 min");
    await tap(page.getByTestId("focus-activity-option-reading"));

    // The countdown at 375px: the digits and the End button fit the screen.
    const remaining = page.getByTestId("focus-remaining");
    await expect(remaining).toHaveText("1:00");
    await expect(page.getByTestId("focus-goal")).toContainText("Reading");
    await expect(page.getByTestId("focus-goal")).toContainText("1 min");
    await expectNoHorizontalOverflow(page);
    const box = await remaining.boundingBox();
    expect(box, "countdown has a box").not.toBeNull();
    expect(box!.x).toBeGreaterThanOrEqual(0);
    expect(box!.x + box!.width).toBeLessThanOrEqual(PHONE.width);
    await expect(page.getByRole("button", { name: "End focus session" })).toBeVisible();

    // Run it to zero: the next wall-clock tick finds the goal elapsed.
    await page.evaluate(() => {
      (window as unknown as { __skewMs: number }).__skewMs = 61_000;
    });

    await expect(focusButton(page, "2 min")).toBeVisible();
    const [row] = focusRows(mockApiState);
    expect(focusRows(mockApiState)).toHaveLength(1);
    expect(row).toMatchObject({ completed: true, duration: 60, focusCategory: "reading", dayNumber: 1 });
    expect(focusDay(mockApiState), "the focus goal stepped once").toBe(2);
    expect(mockApiState.user.currentDay, "meditation progress is unchanged").toBe(1);

    // History names it as a Focus row, and the meditation stats do not move.
    await tap(page.getByRole("button", { name: /^history$/i }));
    await tap(page.getByRole("button", { name: "Session buildup", exact: true }));
    await expect(page.getByText("Focus · Reading", { exact: true })).toBeVisible();
    const sessionsResponse = await page.evaluate(async () => (await fetch("/api/sessions")).json());
    expect(sessionsResponse.stats.streak, "a focus session never moves the streak").toBe(0);
    expect(sessionsResponse.stats.avgClearPercent, "nor the averages").toBe(0);
    expect(sessionsResponse.stats.avgThoughtsPerSession).toBe(0);
  });

  test("End at about 20 seconds saves a not-completed session and keeps the goal", async ({
    page,
    ensureLoggedIn,
    mockApiState,
  }) => {
    await signInOnFocusDay(page, ensureLoggedIn, mockApiState, 1);
    // Freeze the page clock before the timer mounts, so the timer starts at the
    // frozen instant and the skew below is the only elapsed time (no wall-clock
    // drift between the jump and End).
    await page.evaluate(() => {
      (window as unknown as { __freezeAt: number }).__freezeAt = Date.now();
    });
    await openTimer(page, "1 min");

    await page.evaluate(() => {
      (window as unknown as { __skewMs: number }).__skewMs = 20_000;
    });
    await expect(page.getByTestId("focus-remaining")).toHaveText("0:40");
    await tap(page.getByRole("button", { name: "End focus session" }));

    await expect(focusButton(page, "1 min")).toBeVisible();
    expect(focusRows(mockApiState)).toHaveLength(1);
    const [row] = focusRows(mockApiState);
    expect(row.completed).toBe(false);
    expect(row.actualTime).toBeGreaterThanOrEqual(20);
    expect(row.actualTime).toBeLessThan(24);
    expect(focusDay(mockApiState), "an ended session leaves the goal alone").toBe(1);
  });

  test("End before a whole second has passed saves nothing", async ({ page, ensureLoggedIn, mockApiState }) => {
    await signInOnFocusDay(page, ensureLoggedIn, mockApiState, 1);
    // Stop the clock before the timer mounts (it takes its start from the clock
    // at mount), so zero whole seconds have elapsed however slow the setup was.
    await page.evaluate(() => {
      (window as unknown as { __freezeAt: number }).__freezeAt = Date.now();
    });
    await openTimer(page, "1 min");
    await tap(page.getByRole("button", { name: "End focus session" }));

    await expect(focusButton(page, "1 min")).toBeVisible();
    expect(focusRows(mockApiState)).toHaveLength(0);
    expect(focusDay(mockApiState)).toBe(1);
  });

  test("the 2-hour cap reads 2:00:00 and fits the screen", async ({ page, ensureLoggedIn, mockApiState }) => {
    await signInOnFocusDay(page, ensureLoggedIn, mockApiState, 120);
    await expect(focusButton(page, "2 hr")).toBeVisible();

    await openTimer(page, "2 hr");
    const remaining = page.getByTestId("focus-remaining");
    await expect(remaining).toHaveText("2:00:00");
    await expectNoHorizontalOverflow(page);
    const fits = await remaining.evaluate((el) => {
      const box = el.getBoundingClientRect();
      return {
        left: box.left,
        right: box.right,
        clipped: el.scrollWidth > el.clientWidth + 1,
        viewport: document.documentElement.clientWidth,
      };
    });
    expect(fits.left).toBeGreaterThanOrEqual(0);
    expect(fits.right).toBeLessThanOrEqual(fits.viewport);
    expect(fits.clipped, "the digits are not clipped by their own box").toBe(false);
  });

  test("a session finished offline queues, syncs on reconnect and steps the goal once", async ({
    page,
    context,
    ensureLoggedIn,
    mockApiState,
  }) => {
    await signInOnFocusDay(page, ensureLoggedIn, mockApiState, 1);
    await openTimer(page, "1 min");

    link.value = true;
    await context.setOffline(true);
    await page.evaluate(() => {
      (window as unknown as { __skewMs: number }).__skewMs = 61_000;
    });

    // The goal advances on screen as soon as the session is safely queued.
    await expect(focusButton(page, "2 min")).toBeVisible();
    expect(focusRows(mockApiState), "nothing reached the server while offline").toHaveLength(0);

    link.value = false;
    await context.setOffline(false);
    await expect.poll(() => focusRows(mockApiState).length).toBe(1);
    expect(focusRows(mockApiState)[0]).toMatchObject({ completed: true, dayNumber: 1 });
    expect(focusDay(mockApiState), "the goal stepped once, not once per attempt").toBe(2);
    await expect(focusButton(page, "2 min")).toBeVisible();
  });
});
