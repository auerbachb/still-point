import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { BrowserContext } from "@playwright/test";
import { test, expect, handleMockApiRequest } from "../fixtures/auth.fixture";
import { tap } from "../utils/mobile-helpers";

const components = ["block grid", "progress bar", "mind state bar"] as const;

test("session components persist across browser process restarts", async ({
  browser, page, baseURL, ensureLoggedIn, mockApiState,
}, testInfo) => {
  test.setTimeout(120_000);
  await ensureLoggedIn();
  const profile = await mkdtemp(join(tmpdir(), "stillpoint-restart-"));
  let persistent: BrowserContext | undefined;

  async function restart() {
    // Closing a persistent context closes its browser process. Reopening the
    // same on-disk profile restores storage without copying storageState or
    // rerunning a preference seed. The synthetic backend remains outside it.
    await persistent?.close();
    persistent = undefined;
    persistent = await browser.browserType().launchPersistentContext(profile, {
      ...testInfo.project.use.launchOptions,
      headless: true,
      baseURL,
      viewport: page.viewportSize(),
      userAgent: testInfo.project.use.userAgent,
      isMobile: testInfo.project.use.isMobile,
      hasTouch: testInfo.project.use.hasTouch,
      deviceScaleFactor: testInfo.project.use.deviceScaleFactor,
      serviceWorkers: "block",
    });
    await persistent.route("**/api/**", route => {
      const request = route.request();
      const response = handleMockApiRequest(mockApiState, {
        method: request.method(),
        pathname: new URL(request.url()).pathname,
        body: request.postDataJSON(),
      });
      return route.fulfill({ status: response.status, json: response.body });
    });
    const nextPage = persistent.pages()[0] ?? await persistent.newPage();
    await nextPage.goto("/app/settings");
    return nextPage;
  }

  try {
    let current = await restart();
    for (const name of components) {
      await tap(current.getByRole("button", { name: `Hide ${name} on session screen`, exact: true }));
      await expect(current.getByRole("button", { name: `Show ${name} on session screen`, exact: true })).toHaveAttribute("aria-pressed", "false");
    }

    current = await restart();
    for (const name of components) {
      await expect(current.getByRole("button", { name: `Show ${name} on session screen`, exact: true })).toHaveAttribute("aria-pressed", "false");
    }
    await tap(current.getByRole("button", { name: "Show block grid on session screen", exact: true }));

    current = await restart();
    await expect(current.getByRole("button", { name: "Hide block grid on session screen", exact: true })).toHaveAttribute("aria-pressed", "true");
    for (const name of ["progress bar", "mind state bar"]) {
      await expect(current.getByRole("button", { name: `Show ${name} on session screen`, exact: true })).toHaveAttribute("aria-pressed", "false");
    }
    await current.goto("/app/progress");
    await tap(current.getByRole("button", { name: "Begin", exact: true }));
    await expect(current.locator('[data-session-component="block-grid"]')).toHaveCount(1);
    await expect(current.locator('[data-session-component="progress-bar"]')).toHaveCount(0);
    await expect(current.locator('[data-session-component="mind-state-bar"]')).toHaveCount(0);
    await expect(current.locator("[data-session-timer-digits]")).toBeVisible();
  } finally {
    await persistent?.close();
    await rm(profile, { recursive: true, force: true });
  }
});
