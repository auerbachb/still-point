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
