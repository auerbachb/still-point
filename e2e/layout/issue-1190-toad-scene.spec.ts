import { test, expect } from "../fixtures/auth.fixture";
import { tap } from "../utils/mobile-helpers";

for (const reducedMotion of [false, true]) {
  test(`toad scene persists and respects reduced motion=${reducedMotion} @critical`, async ({ page, mockApiState, ensureLoggedIn }, testInfo) => {
    await page.emulateMedia({ reducedMotion: reducedMotion ? "reduce" : "no-preference" });
    await page.clock.install();
    mockApiState.user.currentDay = 128;
    await ensureLoggedIn();
    await tap(page.getByRole("button", { name: "Begin", exact: true }));
    await tap(page.getByRole("button", { name: "Show sand animation", exact: true }));
    const picker = page.getByRole("combobox", { name: "Timer scene", exact: true });
    await picker.selectOption("toad");
    const scene = page.locator('[data-timer-scene="toad"]');
    await expect(scene).toBeVisible();
    await expect(page.locator("[data-session-timer-sand]")).toContainText("remaining");
    expect(await page.evaluate(() => JSON.parse(localStorage.getItem("stillpoint_display_prefs") ?? "{}").sandScene)).toBe("toad");
    const pickerBox = await picker.boundingBox();
    expect(pickerBox?.height).toBeGreaterThanOrEqual(44);
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
    const carrier = scene.locator("[data-timer-carrier]");
    const start = await carrier.getAttribute("transform");
    await page.clock.runFor(1500);
    if (reducedMotion) await expect(carrier).toHaveAttribute("transform", start!);
    else expect(await carrier.getAttribute("transform")).not.toBe(start);
    await testInfo.attach("toad-scene", { body: await scene.screenshot(), contentType: "image/png" });
    await tap(page.getByRole("button", { name: "Show numerical timer", exact: true }));
    await expect(page.locator("[data-session-timer-digits]")).toBeVisible();
    await tap(page.getByRole("button", { name: "Show sand animation", exact: true }));
    await expect(picker).toHaveValue("toad");
  });
}
