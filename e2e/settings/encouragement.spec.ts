import { test, expect } from "../fixtures/auth.fixture";
import { tap, tapWithControlReveal } from "../utils/mobile-helpers";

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
  await tap(action("Begin"));
  await expect(action("Play New start")).toBeVisible();
  await page.evaluate(() => {
    // Keep the clip playing until the sit is paused, regardless of codec support.
    HTMLAudioElement.prototype.play = async () => {};
    HTMLAudioElement.prototype.pause = function() {
      if (this.src.startsWith("blob:")) document.body.dataset.clipStopped = "yes";
    };
  });
  await tapWithControlReveal(page, action("Play New start"));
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
  await page.route("**/api/encouragement", route => {
    if (route.request().method() === "GET") {
      return route.fulfill({ json: enabled
        ? { configured: true, remaining: 3, ownerId: mockApiState.user.id }
        : { configured: false } });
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

  enabled = false;
  await page.reload();
  await expect(action("Play Gentle")).toBeVisible();
  await expect(message).toHaveCount(0);
  await tap(action("Delete Gentle"));
  await expect(page.getByRole("region", { name: "Encouragement clips" })).toHaveCount(0);
  expect(generationRequests).toBe(1);
});
