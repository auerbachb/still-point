import type { Page } from "@playwright/test";
import { test, expect } from "../fixtures/auth.fixture";
import { tap, tapWithControlReveal } from "../utils/mobile-helpers";

const key = "stillpoint_minimal_session_view";
const minimal = '[data-session-view-mode="minimal"]';

async function collapse(page: Page) {
  await tapWithControlReveal(page, page.getByRole("button", { name: "Show only the timer" }));
  await expect(page.locator(minimal)).toBeVisible();
}

test("Escape and the focused keyboard control restore minimal mode", async ({ page, ensureLoggedIn }) => {
  await ensureLoggedIn();
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  await collapse(page);
  await page.keyboard.press("Escape");
  await expect(page.locator('[data-session-view-mode="full"]')).toBeVisible();
  await collapse(page);
  const restore = page.getByRole("button", { name: "show session controls", exact: true });
  for (let i = 0; i < 20 && !(await restore.evaluate(el => el === document.activeElement)); i++) {
    await page.keyboard.press("Tab");
  }
  await expect(restore).toBeFocused();
  const bounds = await restore.boundingBox();
  expect(bounds?.height).toBeGreaterThanOrEqual(44);
  await page.keyboard.press("Enter");
  await expect(page.locator('[data-session-view-mode="full"]')).toBeVisible();
});

test("reload remembers minimal mode for the next sit", async ({ page, ensureLoggedIn }) => {
  await ensureLoggedIn();
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  await collapse(page);
  expect(await page.evaluate(k => localStorage.getItem(k), key)).toBe("true");
  await page.reload();
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  await expect(page.locator(minimal)).toBeVisible();
  await page.keyboard.press("Escape");
  await expect(page.locator('[data-session-view-mode="full"]')).toBeVisible();
  expect(await page.evaluate(k => localStorage.getItem(k), key)).toBe("false");
});

test("drag and right-click leave minimal mode in place", async ({ page, ensureLoggedIn }) => {
  await ensureLoggedIn();
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  await collapse(page);
  const timer = page.locator("[data-session-timer-digits]");
  const box = await timer.boundingBox();
  expect(box).not.toBeNull();
  const x = box!.x + box!.width / 2;
  const y = box!.y + box!.height / 2;
  await page.mouse.move(x, y);
  await page.mouse.down();
  await page.mouse.move(x, y + 35, { steps: 5 });
  await page.mouse.up();
  await expect(page.locator(minimal)).toBeVisible();
  await timer.click({ button: "right" });
  await expect(page.locator(minimal)).toBeVisible();
});

test("a refused preference write still toggles the live sit", async ({ page, ensureLoggedIn }) => {
  await page.addInitScript(k => {
    const original = Storage.prototype.setItem;
    Storage.prototype.setItem = function (name: string, value: string) {
      if (name === k) throw new DOMException("Preference storage refused", "QuotaExceededError");
      return original.call(this, name, value);
    };
  }, key);
  await ensureLoggedIn();
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  await collapse(page);
  expect(await page.evaluate(k => localStorage.getItem(k), key)).toBeNull();
  await page.keyboard.press("Escape");
  await expect(page.locator('[data-session-view-mode="full"]')).toBeVisible();
  await collapse(page);
});

test("holding the timer opens note capture and saving keeps the session minimal", async ({ page, ensureLoggedIn, mockApiState }) => {
  await ensureLoggedIn();
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  await collapse(page);
  const timer = page.locator("[data-session-timer-digits]");
  await timer.hover();
  const input = page.getByPlaceholder("thought I need to not forget");
  await page.mouse.down();
  try {
    await expect(input).toBeFocused();
  } finally {
    await page.mouse.up();
  }
  await input.fill("Note captured while minimal");
  await input.press("Enter");
  await expect(input).toHaveCount(0);
  await expect(page.locator(minimal)).toBeVisible();
  await expect(page.getByRole("button", { name: "show session controls" })).toBeVisible();
  await page.keyboard.press("Escape");
  await tapWithControlReveal(page, page.getByRole("button", { name: /end early/i }));
  await expect.poll(() => mockApiState.thoughts.map(t => t.text)).toEqual(["Note captured while minimal"]);
});
