import { test, expect } from "../fixtures/auth.fixture";

for (const held of [false, true]) {
  test(`journal drops ${held ? "an in-flight response" : "loaded notes"} when another account is adopted`, async ({ page, ensureLoggedIn, mockApiState }) => {
    await ensureLoggedIn();
    const owner = mockApiState.user.id;
    let release!: () => void;
    let entered!: () => void;
    let releaseNew!: () => void;
    const newGate = new Promise<void>(resolve => { releaseNew = resolve; });
    const oldRequested = new Promise<void>(resolve => { entered = resolve; });
    const gate = new Promise<void>(resolve => { release = resolve; });
    await page.route("**/api/thoughts", async route => {
      const firstOwner = mockApiState.user.id === owner;
      if (firstOwner) {
        entered();
        if (held) await gate;
      } else if (!held) await newGate;
      await route.fulfill({ json: { thoughts: [{ id: firstOwner ? "old" : "new", sessionId: "sit", dayNumber: 1, timeInSession: -1, text: firstOwner ? "Private note from the previous account" : "Current account reflection" }] } }).catch(() => {});
    });
    await page.goto("/app/journal");
    await oldRequested;
    if (!held) await expect(page.getByText("Private note from the previous account", { exact: true })).toBeVisible();
    mockApiState.user = { ...mockApiState.user, id: "journal-second-account", username: "journal_second", email: "journal-second@stillpoint.test" };
    await page.evaluate(() => navigator.serviceWorker.dispatchEvent(new MessageEvent("message", { data: { type: "flush-offline-session-queue", sessionSynced: true } })));
    await expect.poll(() => page.evaluate(() => JSON.parse(localStorage.getItem("stillpoint_cached_user_v1") ?? "null")?.id)).toBe("journal-second-account");
    // The outgoing notes must disappear while the new account is still loading.
    if (!held) {
      await expect(page.getByText("Private note from the previous account", { exact: true })).toHaveCount(0);
    }
    releaseNew();
    release();
    await expect(page.getByText("Current account reflection", { exact: true })).toBeVisible();
    await expect(page.getByText("Private note from the previous account", { exact: true })).toHaveCount(0);
    await expect(page).toHaveURL(/\/app\/journal$/);
  });
}
