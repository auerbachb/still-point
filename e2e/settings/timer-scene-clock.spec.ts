import { test, expect } from "../fixtures/auth.fixture";
import { tap, tapWithControlReveal } from "../utils/mobile-helpers";

// #1190, #1278. Keep the browser's interval running but move the clock in
// jumps, as when a tab misses callbacks. Every scene uses the same sit clock.
for (const scene of ["sand", "toad", "ambient-fill"] as const) {
  test(`${scene} freezes while paused and catches up after a missed minute @critical`, async ({
    page, mockApiState, ensureLoggedIn,
  }, testInfo) => {
    await page.emulateMedia({ reducedMotion: "reduce" });
    mockApiState.authenticated = true;
    mockApiState.user.currentDay = 128; // Standard ten-minute sit.
    await ensureLoggedIn();
    const start = Date.now();
    const jump = (seconds: number) => page.clock.setFixedTime(start + seconds * 1000);
    await jump(0);
    await tap(page.getByRole("button", { name: "Begin", exact: true }));
    await page.getByRole("combobox", { name: "Timer display", exact: true })
      .selectOption(scene === "ambient-fill" ? scene : "carrier");
    if (scene !== "ambient-fill") {
      await page.getByRole("combobox", { name: "Timer scene", exact: true }).selectOption(scene);
    }
    const drawing = page.locator(`[data-timer-scene="${scene}"]`);
    await expect(drawing).toBeVisible();
    const carrier = drawing.locator("[data-timer-carrier]");
    const remaining = page.locator("[data-session-timer-visual]");
    await jump(190);
    await expect(remaining).toContainText("6 minutes 50 seconds remaining");
    await tapWithControlReveal(page, page.getByRole("button", { name: "pause", exact: true }));
    const geometry = () => drawing.evaluate(svg => svg.innerHTML);
    const still = await geometry();
    const stationary = scene !== "ambient-fill" ? await carrier.getAttribute("transform") : null;

    await jump(250);
    await expect(remaining).toContainText("6 minutes 50 seconds remaining");
    expect(await geometry()).toBe(still);
    await tapWithControlReveal(page, page.getByRole("button", { name: "resume", exact: true }));
    await jump(315);
    await expect(remaining).toContainText("5 minutes 45 seconds remaining");
    expect(await geometry()).not.toBe(still);
    if (stationary !== null) await expect(carrier).toHaveAttribute("transform", stationary);
    await testInfo.attach(scene, { body: await drawing.screenshot(), contentType: "image/png" });
  });
}

// #1278: the completion screen waits for the session upload. During that
// window the timer is inactive but still represents the just-finished sit.
test("ambient fill stays full at the 40-minute deadline while saving @critical", async ({
  page, mockApiState, ensureLoggedIn,
}) => {
  mockApiState.authenticated = true;
  mockApiState.user.currentDay = 128;
  await ensureLoggedIn();
  const start = Date.now();
  const jump = (seconds: number) => page.clock.setFixedTime(start + seconds * 1000);
  await jump(0);
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  const display = page.getByRole("combobox", { name: "Timer display", exact: true });
  await display.selectOption("ambient-fill");
  const extend = page.getByRole("button", { name: "Add five minutes to this session" });
  for (let i = 0; i < 6; i++) await tap(extend);
  const visual = page.locator("[data-session-timer-visual]");
  await expect(visual).toHaveText("40 minutes 0 seconds remaining");
  await jump(2399);
  await expect(visual).toHaveText("0 minutes 1 second remaining");

  let release!: () => void;
  const pending = new Promise<void>(resolve => { release = resolve; });
  let saves = 0;
  await page.route("**/api/sessions", async route => {
    if (route.request().method() === "POST") {
      saves++;
      await pending;
    }
    await route.fallback();
  });
  try {
    await jump(2400);
    await expect.poll(() => saves).toBe(1);
    await expect(page.getByRole("button", { name: "resume", exact: true })).toBeDisabled();
    await expect(visual).toHaveText("0 minutes 0 seconds remaining");
    await expect(visual.locator("rect")).toHaveAttribute("height", "92");
    await display.selectOption("number");
    await expect(page.locator("[data-session-timer-digits]")).toHaveText("0:00");
  } finally {
    release();
  }
  await expect(page.getByRole("heading", { name: /Day .* Complete/i })).toBeVisible();
  expect(saves).toBe(1);
  expect(mockApiState.sessions).toMatchObject([{ completed: true, actualTime: 2400 }]);
});
