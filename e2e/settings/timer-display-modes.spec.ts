import { test, expect } from "../fixtures/auth.fixture";
import { tap, tapWithControlReveal } from "../utils/mobile-helpers";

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
    // The session's entrance can translate the whole screen. Measure the
    // shape within its SVG so that transition is not mistaken for a pulse.
    const shapeBounds = () => scene.locator("circle").last().evaluate(element => {
      if (!(element instanceof SVGElement) || !element.ownerSVGElement) throw new Error("Expected an SVG circle");
      const shape = element.getBoundingClientRect();
      const svg = element.ownerSVGElement.getBoundingClientRect();
      return { x: shape.left - svg.left, y: shape.top - svg.top, width: shape.width, height: shape.height };
    });
    const outline = await shapeBounds();
    const initial = Number(await scene.locator("rect").getAttribute("height"));
    await page.clock.runFor(3000);
    expect(Number(await scene.locator("rect").getAttribute("height"))).toBeGreaterThan(initial);
    const after = await shapeBounds();
    for (const key of ["x", "y", "width", "height"] as const) expect(after[key]).toBeCloseTo(outline[key], 3);
    await expect(page.locator("[data-session-timer-visual]")).toContainText("remaining");
    await expect(page.getByRole("combobox", { name: "Timer scene", exact: true })).toHaveCount(0);
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  });
}

test("future mode fallback and temporary minimal view leave saved choices intact @critical", async ({ page, ensureLoggedIn }) => {
  await ensureLoggedIn();
  const legacy = JSON.stringify({ showTimer: false, sandAnimation: true, sandScene: "toad", showBlockGrid: false });
  const future = JSON.stringify({ version: 2, mode: "future-shape" });
  await page.evaluate(({ legacy, future }) => {
    localStorage.setItem("stillpoint_display_prefs", legacy);
    localStorage.setItem("stillpoint_timer_display_mode", future);
  }, { legacy, future });
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  await expect(page.locator("[data-session-timer-digits]")).toHaveAttribute("aria-hidden", "false");
  const assertSaved = async () => {
    expect(await page.evaluate(() => localStorage.getItem("stillpoint_display_prefs"))).toBe(legacy);
    expect(await page.evaluate(() => localStorage.getItem("stillpoint_timer_display_mode"))).toBe(future);
  };
  await assertSaved();
  await tapWithControlReveal(page, page.getByRole("button", { name: "Show only the timer", exact: true }));
  await assertSaved();
  await page.getByRole("button", { name: "show session controls", exact: true }).focus();
  await page.keyboard.press("Enter");
  await expect(page.getByRole("combobox", { name: "Timer display", exact: true })).toBeVisible();
  await assertSaved();
});
