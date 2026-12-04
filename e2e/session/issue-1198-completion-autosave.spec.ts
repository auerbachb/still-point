import type { Page } from "@playwright/test";
import { test, expect, type MockApiState } from "../fixtures/auth.fixture";
import { seedTrackingControlsUnlocked, tap, tapWithControlReveal } from "../utils/mobile-helpers";

// #1198 / #787: the completion screen's autosave (#753) and its single
// "save and return to home" button, driven in a real browser.
//
// Scope, stated plainly: the web screen no longer has focus/happiness sliders
// (the ratings were retired under #766), so the "slider" half of the Issue #787
// line has nothing to assert; the mood matrix is what carries it now. What the
// stand-in API stores is what a reload reads back. This does not model the real
// database or the server's idempotency, which the route's own integration tests
// cover; it proves the page sends the right writes at the right time and that
// the screen leaves for Home.

type StoredMood = Record<string, { before: number | null; after: number | null }>;

/** Layer `PATCH /api/sessions/by-session/:id` over the auth fixture, storing
 *  the mood on the session row the fixture keeps, merged as the real route
 *  does and cleared by `null`. */
async function installMoodRoute(page: Page, state: MockApiState, writes: Array<unknown>) {
  await page.route("**/api/sessions/by-session/*", async (route) => {
    const request = route.request();
    if (request.method() !== "PATCH") return route.fallback();
    const sessionId = new URL(request.url()).pathname.split("/").pop();
    const body = request.postDataJSON() as { moodMatrix: StoredMood | null };
    writes.push(body);
    const row = state.sessions.find((s) => s.id === sessionId) as
      | (MockApiState["sessions"][number] & { moodMatrix?: StoredMood | null })
      | undefined;
    if (!row) {
      return route.fulfill({ status: 404, contentType: "application/json", body: JSON.stringify({ error: "Session not found" }) });
    }
    row.moodMatrix = body.moodMatrix === null ? null : { ...(row.moodMatrix ?? {}), ...body.moodMatrix };
    return route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify({ session: row }) });
  });
}

async function finishASitToCompletion(page: Page) {
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  await tapWithControlReveal(page, page.getByRole("button", { name: /end early/i }));
  await expect(page.getByRole("heading", { name: /Day .* Complete/i })).toBeVisible();
}

function noteField(page: Page) {
  return page.getByRole("textbox", { name: "end-of-session note" });
}

function storedNote(state: MockApiState): string[] {
  return state.thoughts.filter((t) => t.timeInSession === -1).map((t) => t.text);
}

test.describe("completion screen autosave and return (#787)", () => {
  test("a typed note and a mood tap save on their own, and survive a reload", async ({
    page,
    ensureLoggedIn,
    mockApiState,
  }) => {
    const moodWrites: unknown[] = [];
    await installMoodRoute(page, mockApiState, moodWrites);
    await seedTrackingControlsUnlocked(page);
    await ensureLoggedIn();
    await finishASitToCompletion(page);

    await noteField(page).fill("settled after the third block");
    await tap(page.getByRole("button", { name: "Calm before: 2" }));
    await tap(page.getByRole("button", { name: "Calm after: 4" }));
    await expect(page.getByRole("button", { name: "Calm after: 4" })).toHaveAttribute("aria-pressed", "true");

    // Nothing was pressed to save: the autosave status lines say so.
    await expect(page.getByText("note saved")).toBeVisible();
    await expect(page.getByText("mood saved")).toBeVisible();
    expect(storedNote(mockApiState)).toEqual(["settled after the third block"]);
    expect(moodWrites.at(-1)).toEqual({ moodMatrix: { calm: { before: 2, after: 4 } } });

    // Reload the app, as the issue asks: what the server holds is still there,
    // and History lists the sit.
    await page.reload();
    await expect(page.getByRole("button", { name: "Begin", exact: true })).toBeVisible();
    const { sessions, thoughts } = await page.evaluate(async () => ({
      sessions: (await (await fetch("/api/sessions")).json()).sessions,
      thoughts: (await (await fetch("/api/thoughts")).json()).thoughts,
    }));
    expect(sessions).toHaveLength(1);
    expect(sessions[0].moodMatrix).toEqual({ calm: { before: 2, after: 4 } });
    expect(thoughts.map((t: { text: string }) => t.text)).toEqual(["settled after the third block"]);
    await tap(page.getByRole("button", { name: /^history$/i }));
    await tap(page.getByRole("button", { name: "Session buildup", exact: true }));
    await expect(page.getByText("Session 1", { exact: true })).toBeVisible();
  });

  test("save and return to home sends an edit still waiting on its timer, then lands on Home", async ({
    page,
    ensureLoggedIn,
    mockApiState,
  }) => {
    const moodWrites: unknown[] = [];
    await installMoodRoute(page, mockApiState, moodWrites);
    await seedTrackingControlsUnlocked(page);
    await ensureLoggedIn();
    await finishASitToCompletion(page);

    // Hold the debounce clock while performing real UI edits. Slow WebKit
    // actionability/scroll checks can otherwise use up the 800 ms window and
    // turn this into a test of autosave instead of Return's pending-edit flush.
    const freezeAt = new Date(Date.now() + 60_000);
    await page.clock.install({ time: new Date(freezeAt.getTime() - 60_000) });
    await page.clock.pauseAt(freezeAt);
    await noteField(page).fill("left right away");
    await tap(page.getByRole("button", { name: "Energy after: 3" }));
    // Nothing has been stored yet: were the autosave to have fired already this
    // test would prove nothing about the return button, so fail loudly instead.
    expect(storedNote(mockApiState), "the debounce must not have fired before Return").toEqual([]);
    expect(moodWrites, "mood must also remain pending before Return").toEqual([]);
    const returnButton = page.getByTestId("completion-return-bottom");
    await expect(returnButton).toHaveText("save and return to home");
    await tap(returnButton);

    await expect(page.getByRole("button", { name: "Begin", exact: true })).toBeVisible();
    await expect(page.getByRole("heading", { name: /Day .* Complete/i })).toHaveCount(0);
    expect(storedNote(mockApiState)).toEqual(["left right away"]);
    expect(moodWrites).toContainEqual({ moodMatrix: { energy: { before: null, after: 3 } } });
    expect(mockApiState.sessions).toHaveLength(1);
  });

  test("emptying a saved note clears it, and the top return button saves the same way", async ({
    page,
    ensureLoggedIn,
    mockApiState,
  }) => {
    await installMoodRoute(page, mockApiState, []);
    await seedTrackingControlsUnlocked(page);
    await ensureLoggedIn();
    await finishASitToCompletion(page);

    await noteField(page).fill("short lived");
    await expect(page.getByText("note saved")).toBeVisible();
    expect(storedNote(mockApiState)).toEqual(["short lived"]);

    // The clear reaches the server through the same batch route (#792). The
    // auth fixture has no delete model, so this layer deletes the session's
    // completion note the way the real route does, then lets the fixture answer.
    await page.route("**/api/thoughts/batch", async (route) => {
      const body = route.request().postDataJSON() as { sessionId?: string; clearCompletionNote?: true };
      if (body?.clearCompletionNote) {
        mockApiState.thoughts = mockApiState.thoughts.filter(
          (t) => !(t.timeInSession === -1 && t.sessionId === body.sessionId),
        );
      }
      return route.fallback();
    });
    const savedSession = mockApiState.sessions[0];
    const clearRequest = page.waitForRequest(
      (req) => req.url().endsWith("/api/thoughts/batch") && req.postDataJSON()?.clearCompletionNote === true,
    );
    await noteField(page).fill("");
    await tap(page.getByTestId("completion-return-top"));
    const clearBody = (await clearRequest).postDataJSON();
    expect(clearBody.sessionId, "the clear names the session that was just saved").toBe(savedSession.id);
    expect(clearBody.dayNumber).toBe((savedSession as { dayNumber?: number }).dayNumber);
    expect(clearBody.thoughts).toEqual([]);
    await expect.poll(() => storedNote(mockApiState), "the note is gone from the stored thoughts").toEqual([]);
    await expect(page.getByRole("button", { name: "Begin", exact: true })).toBeVisible();
  });
});
