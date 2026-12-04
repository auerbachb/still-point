import { test, expect } from "../fixtures/auth.fixture";
import { tap } from "../utils/mobile-helpers";

test("timer mode persists from Settings and switching keeps elapsed time @critical", async ({ page, ensureLoggedIn }) => {
  await page.clock.install();
  await ensureLoggedIn();
  await tap(page.getByRole("button", { name: "settings", exact: true }));
  const setting = page.getByRole("combobox", { name: "Timer display", exact: true });
  await setting.selectOption("blocks");
  await page.reload();
  await expect(setting).toHaveValue("blocks");
  await page.goto("/app/progress");
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  await expect(page.locator('[data-session-component="block-grid"]')).toBeVisible();
  await expect(page.locator("[data-session-timer-digits]")).toHaveAttribute("aria-hidden", "true");
  await expect(page.locator("[data-session-timer-accessible]")).toContainText("remaining");
  await page.clock.runFor(5000);
  const before = await page.locator("[data-session-timer-digits]").textContent();
  await page.getByRole("combobox", { name: "Timer display", exact: true }).selectOption("number");
  await expect(page.locator("[data-session-timer-digits]")).toHaveText(before!);
  await expect(page.locator("[data-session-timer-digits]")).toHaveAttribute("aria-hidden", "false");
  await expect(page.locator('[data-session-component="block-grid"]')).toHaveCount(0);
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
});

for (const reduced of [false, true]) {
  test(`ambient fill is a stationary shape with reduced motion=${reduced} @critical`, async ({ page, ensureLoggedIn }) => {
    await page.emulateMedia({ reducedMotion: reduced ? "reduce" : "no-preference" });
    await page.clock.install();
    await ensureLoggedIn();
    await tap(page.getByRole("button", { name: "Begin", exact: true }));
    await page.getByRole("combobox", { name: "Timer display", exact: true }).selectOption("ambient-fill");
    const scene = page.locator('[data-timer-scene="ambient-fill"]');
    await expect(scene).toBeVisible();
    const outline = await scene.locator("circle").last().boundingBox();
    const initial = Number(await scene.locator("rect").getAttribute("height"));
    await page.clock.runFor(3000);
    expect(Number(await scene.locator("rect").getAttribute("height"))).toBeGreaterThan(initial);
    expect(await scene.locator("circle").last().boundingBox()).toEqual(outline);
    await expect(page.locator("[data-session-timer-visual]")).toContainText("remaining");
    await expect(page.getByRole("combobox", { name: "Timer scene", exact: true })).toHaveCount(0);
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  });
}
