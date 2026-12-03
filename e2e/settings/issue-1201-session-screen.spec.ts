import { test, expect } from "../fixtures/auth.fixture";
import { tap, tapWithControlReveal } from "../utils/mobile-helpers";

const components = [
  ["block grid", "block-grid"],
  ["progress bar", "progress-bar"],
  ["mind state bar", "mind-state-bar"],
] as const;

// Exercise the Settings controls themselves. Seeding localStorage on every
// navigation would conceal a broken settings writer or reload persistence.
test.describe("#1201 session-screen settings in the browser", () => {
  test("hidden components survive reload, leave controls usable, and can be restored", async ({ page, ensureLoggedIn }) => {
    await ensureLoggedIn();
    await tap(page.getByRole("button", { name: "settings", exact: true }));
    for (const [label] of components) {
      await tap(page.getByRole("button", { name: `Hide ${label} on session screen`, exact: true }));
      await expect(page.getByRole("button", { name: `Show ${label} on session screen`, exact: true })).toHaveAttribute("aria-pressed", "false");
    }

    await page.reload();
    for (const [label] of components) {
      await expect(page.getByRole("button", { name: `Show ${label} on session screen`, exact: true })).toHaveAttribute("aria-pressed", "false");
    }
    await tap(page.getByRole("button", { name: "home", exact: true }));
    await tap(page.getByRole("button", { name: "Begin", exact: true }));
    for (const [, name] of components) {
      await expect(page.locator(`[data-session-component="${name}"]`)).toHaveCount(0);
    }
    await expect(page.locator("[data-session-timer-digits]")).toBeVisible();
    await tapWithControlReveal(page, page.getByRole("button", { name: "pause", exact: true }));
    await tapWithControlReveal(page, page.getByRole("button", { name: "resume", exact: true }));
    await tapWithControlReveal(page, page.getByRole("button", { name: "Show sand animation", exact: true }));
    await expect(page.locator("[data-session-timer-sand]")).toBeVisible();
    await tapWithControlReveal(page, page.getByRole("button", { name: "Show numerical timer", exact: true }));
    await expect(page.locator("[data-session-timer-digits]")).toBeVisible();
    await tapWithControlReveal(page, page.getByRole("button", { name: /end early/i }));
    await tap(page.getByTestId("completion-return-bottom"));

    await tap(page.getByRole("button", { name: "settings", exact: true }));
    for (const [label] of components) {
      await tap(page.getByRole("button", { name: `Show ${label} on session screen`, exact: true }));
    }
    await page.reload();
    for (const [label] of components) {
      await expect(page.getByRole("button", { name: `Hide ${label} on session screen`, exact: true })).toHaveAttribute("aria-pressed", "true");
    }
    await tap(page.getByRole("button", { name: "home", exact: true }));
    await tap(page.getByRole("button", { name: "Begin", exact: true }));
    for (const [, name] of components) {
      await expect(page.locator(`[data-session-component="${name}"]`)).toHaveCount(1);
    }
  });

  test("minimal view overrides a mixed layout and restores the saved choices", async ({ page, ensureLoggedIn }) => {
    await ensureLoggedIn();
    await tap(page.getByRole("button", { name: "settings", exact: true }));
    await tap(page.getByRole("button", { name: "Hide block grid on session screen", exact: true }));
    await tap(page.getByRole("button", { name: "home", exact: true }));
    await tap(page.getByRole("button", { name: "Begin", exact: true }));
    await tapWithControlReveal(page, page.getByRole("button", { name: "Show only the timer", exact: true }));
    for (const [, name] of components) {
      await expect(page.locator(`[data-session-component="${name}"]`)).toHaveCount(0);
    }
    await expect(page.locator("[data-session-timer-digits]")).toBeVisible();
    // The accessibility restore control becomes visible on keyboard focus.
    await page.getByRole("button", { name: "show session controls", exact: true }).focus();
    await page.keyboard.press("Enter");
    await expect(page.locator('[data-session-component="block-grid"]')).toHaveCount(0);
    await expect(page.locator('[data-session-component="progress-bar"]')).toHaveCount(1);
    await expect(page.locator('[data-session-component="mind-state-bar"]')).toHaveCount(1);
    await expect.poll(() => page.evaluate(() => JSON.parse(localStorage.getItem("stillpoint_display_prefs")!).showBlockGrid)).toBe(false);
  });
});
