import { test, expect } from "../fixtures/auth.fixture";
import { tap, tapWithControlReveal } from "../utils/mobile-helpers";

// Avoid depending on codec support or the duration of the fixture recording.
function holdPlayback() {
  HTMLAudioElement.prototype.play = async () => {};
  HTMLAudioElement.prototype.pause = function() {
    if (this.src.startsWith("blob:")) document.body.dataset.clipStopped = "yes";
  };
}

test("consented previews are saved per account and a paused sit stops playback @critical", async ({ page, ensureLoggedIn, mockApiState }) => {
  await ensureLoggedIn();
  await page.route("**/api/encouragement", route => route.request().method() === "GET"
    ? route.fulfill({ json: { configured: true, remaining: 3, ownerId: mockApiState.user.id } })
    : route.fulfill({ headers: { "X-Previews-Remaining": "2" }, contentType: "audio/mpeg", path: "public/audio/voice-countdown/7.mp3" }));
  const action = (name: string) => page.getByRole("button", { name, exact: true });
  await tap(action("settings"));
  await page.getByLabel("Encouragement message").fill("Start again");
  await expect(action("Create preview")).toBeDisabled();
  await page.getByLabel(/Send this message to OpenAI/).check();
  await tap(action("Create preview"));
  await expect(action("Play preview")).toBeVisible();
  await page.getByLabel("Clip nickname").fill("New start");
  await tap(action("Save clip"));
  await expect(action("Play New start")).toBeVisible();
  await page.reload();
  await expect(action("Play New start")).toBeVisible();
  const original = mockApiState.user.id;
  mockApiState.user.id = "second-account";
  await page.reload();
  await expect(page.getByLabel("Encouragement message")).toBeVisible();
  await expect(action("Play New start")).toHaveCount(0);
  mockApiState.user.id = original;
  await page.goto("/app");
  await page.evaluate(() => localStorage.setItem("stillpoint_tracking_controls_unlocked", "true"));
  await tap(action("Begin"));
  await expect(action("Play New start")).toBeVisible();
  await page.evaluate(holdPlayback);
  await expect(page.getByRole("button", { name: /Hold for light distraction/ })).toBeVisible();
  await action("Play New start").press("Space");
  await expect(action("Stop New start")).toBeVisible();
  await tapWithControlReveal(page, action("pause"));
  await expect(page.locator("body")).toHaveAttribute("data-clip-stopped", "yes");
  await expect(action("Stop New start")).toHaveCount(0);
  await page.goto("/app/settings");
  await tap(action("Delete New start"));
  await expect(action("Play New start")).toHaveCount(0);
});

test("another tab signing out discards drafts and consent, while saved clips survive disabled generation @critical", async ({ page, context, ensureLoggedIn, mockApiState }) => {
  await ensureLoggedIn();
  let enabled = true;
  let generationRequests = 0;
  let staleStatus: Promise<void> | undefined;
  await page.route("**/api/encouragement", async route => {
    if (route.request().method() === "GET") {
      if (staleStatus) {
        await staleStatus;
        return route.fulfill({ json: { configured: false, ownerId: "other-account" } });
      }
      return route.fulfill({ json: enabled
        ? { configured: true, remaining: 3, ownerId: mockApiState.user.id }
        : { configured: false, ownerId: mockApiState.user.id } });
    }
    generationRequests++;
    return route.fulfill({ headers: { "X-Previews-Remaining": "2" },
      contentType: "audio/mpeg", path: "public/audio/voice-countdown/7.mp3" });
  });
  const action = (name: string) => page.getByRole("button", { name, exact: true });
  const message = page.getByLabel("Encouragement message");
  const consent = page.getByLabel(/Send this message to OpenAI/);
  await tap(action("settings"));
  await message.fill("A kind reminder");
  await consent.check();
  await message.fill("A different message");
  await expect(consent).not.toBeChecked();
  await consent.check();
  await tap(action("Create preview"));
  await page.getByLabel("Clip nickname").fill("Gentle");
  await tap(action("Save clip"));
  await expect(action("Play Gentle")).toBeVisible();
  await message.fill("Private draft");
  await consent.check();

  const other = await context.newPage();
  await other.route("**/same-origin-tab", route => route.fulfill({ contentType: "text/html", body: "test" }));
  await other.goto("/same-origin-tab");
  const cached = await other.evaluate(() => {
    const user = localStorage.getItem("stillpoint_cached_user_v1")!;
    localStorage.removeItem("stillpoint_cached_user_v1");
    return user;
  });
  await expect(message).toHaveCount(0);
  await expect(action("Play Gentle")).toHaveCount(0);
  await other.evaluate(user => localStorage.setItem("stillpoint_cached_user_v1", user), cached);
  await expect(message).toHaveValue("");
  await expect(consent).not.toBeChecked();
  await other.close();

  // A second account can own the session cookie before the shared cache
  // has changed. A delayed status must also stop audio already in progress.
  let release!: () => void;
  staleStatus = new Promise<void>(resolve => { release = resolve; });
  await page.reload();
  await page.evaluate(holdPlayback);
  await tap(action("Play Gentle"));
  await expect(action("Stop Gentle")).toBeVisible();
  release();
  await expect(page.locator("body")).toHaveAttribute("data-clip-stopped", "yes");
  await expect(action("Play Gentle")).toHaveCount(0);

  staleStatus = undefined;
  enabled = false;
  await page.reload();
  await expect(action("Play Gentle")).toBeVisible();
  await expect(message).toHaveCount(0);
  await tap(action("Delete Gentle"));
  await expect(page.getByRole("region", { name: "Encouragement clips" })).toHaveCount(0);
  expect(generationRequests).toBe(1);
});

test("late settings responses cannot restore a stale clip owner, and deletion is owner-bound", async ({
  page, ensureLoggedIn, mockApiState,
}) => {
  await ensureLoggedIn();
  const first = mockApiState.user.id;
  await tap(page.getByRole("button", { name: "settings", exact: true }));
  const key = "stillpoint_cached_user_v1";
  await page.route("**/api/settings", async route => {
    expect(route.request().headers()["x-expected-user-id"]).toBe(first);
    // Simulate another tab switching accounts while PATCH is in flight.
    await page.evaluate(key => {
      const user = JSON.parse(localStorage.getItem(key)!);
      localStorage.setItem(key, JSON.stringify({ ...user, id: "second" }));
    }, key);
    await route.fulfill({ json: { user: { ...mockApiState.user, isPublic: true } } });
  });
  const toggle = page.getByRole("button", { name: "Enable public board" });
  const updated = page.waitForResponse("**/api/settings");
  await tap(toggle);
  await updated;
  await expect(toggle).toBeEnabled();
  expect(await page.evaluate(key => JSON.parse(localStorage.getItem(key)!).id, key)).toBe("second");

  await page.route("**/api/account", route => {
    expect(route.request().headers()["x-expected-user-id"]).toBe(first);
    return route.fulfill({ status: 409, json: { error: "Account changed. Reload before continuing." } });
  });
  await tap(page.getByTestId("delete-account-trigger"));
  await tap(page.getByTestId("delete-account-confirm"));
  await expect(page.getByText("Account changed. Reload before continuing.")).toBeVisible();
  expect(mockApiState.authenticated).toBe(true);
});
