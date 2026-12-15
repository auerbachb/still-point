import { test, expect } from "../fixtures/auth.fixture";
import { tap, tapWithControlReveal } from "../utils/mobile-helpers";

test("#723 native Chromium quota failure can be retried without leaving completion", async ({ page, browserName, ensureLoggedIn, mockApiState }) => {
  test.skip(browserName !== "chromium", "Native quota override uses Chromium DevTools Protocol");
  await ensureLoggedIn();
  const origin = new URL(page.url()).origin;
  const cdp = await page.context().newCDPSession(page);
  try {
    // The browser refuses real IndexedDB writes. Do not replace open(), the
    // transaction, or the queue with JavaScript stubs.
    await cdp.send("Storage.overrideQuotaForOrigin", { origin, quotaSize: 1 });
    await tap(page.getByRole("button", { name: "Begin", exact: true }));
    await page.context().setOffline(true);
    await tapWithControlReveal(page, page.getByRole("button", { name: /end early/i }));
    const banner = page.getByTestId("completion-not-stored");
    await expect(banner).toContainText("this sit was not saved");
    await expect(banner).toContainText("leaving loses the sit");
    // The completion alert owns the warning (#717); do not duplicate it with
    // a strip or promise that progress was saved while the write is refused.
    await expect(page.getByText("OFFLINE · SIT NOT SAVED", { exact: true })).toHaveCount(0);
    await expect(page.getByText("OFFLINE · SAVED PROGRESS", { exact: true })).toHaveCount(0);
    await expect(page.getByRole("textbox")).toHaveCount(0);
    await expect(page.getByTestId("mood-matrix")).toHaveCount(0);
    await expect(page.getByRole("slider")).toHaveCount(0);
    expect(mockApiState.sessions).toHaveLength(0);

    await tap(page.getByRole("button", { name: "retry save", exact: true }));
    const retry = page.getByRole("button", { name: "still not saved — retry", exact: true });
    await expect(retry).toBeEnabled();
    await expect(banner).toBeVisible();
    expect(mockApiState.sessions).toHaveLength(0);

    // Lift the browser's native quota restriction, then reconnect and retry
    // the same completion. The backend is the repository's stand-in API.
    await cdp.send("Storage.overrideQuotaForOrigin", { origin });
    await page.context().setOffline(false);
    await tap(retry);
    await expect(banner).toHaveCount(0);
    await expect(page.getByRole("textbox", { name: "end-of-session note" })).toBeVisible();
    await expect(page.getByTestId("mood-matrix")).toBeVisible();
    await expect.poll(() => mockApiState.sessions.length).toBe(1);
    await expect(page.getByText("OFFLINE · SIT NOT SAVED", { exact: true })).toHaveCount(0);
    await tap(page.getByTestId("completion-return-bottom"));
    await expect(page.getByRole("button", { name: "Begin", exact: true })).toBeVisible();
    expect(mockApiState.sessions).toHaveLength(1);
  } finally {
    await cdp.send("Storage.overrideQuotaForOrigin", { origin });
    await page.context().setOffline(false);
    await cdp.detach();
  }
});

test("#723 leaving a refused sit withdraws the offline promise until another sit saves", async ({
  page, browserName, ensureLoggedIn, mockApiState,
}) => {
  test.skip(browserName !== "chromium", "Native quota override uses Chromium DevTools Protocol");
  await ensureLoggedIn();
  const origin = new URL(page.url()).origin;
  const cdp = await page.context().newCDPSession(page);
  const begin = page.getByRole("button", { name: "Begin", exact: true });
  const strip = page.getByTestId("offline-indicator");
  try {
    // Bootstrap from cached identity while the document itself remains reachable.
    await page.route("**/api/**", route => route.abort("internetdisconnected"));
    await page.reload();
    await expect(strip).toHaveText("OFFLINE · SAVED PROGRESS");
    await cdp.send("Storage.overrideQuotaForOrigin", { origin, quotaSize: 1 });
    await tap(begin);
    await tapWithControlReveal(page, page.getByRole("button", { name: /end early/i }));
    await expect(page.getByTestId("completion-not-stored")).toBeVisible();
    await tap(page.getByTestId("completion-return-bottom"));
    // The old page also shows the strip briefly while navigation is pending.
    // Assert against the remounted Home route, where the warning used to vanish.
    await expect(page).toHaveURL(/\/app\/progress$/);
    await expect(strip).toHaveText("OFFLINE · SIT NOT SAVED");
    await expect(strip).toHaveAccessibleName(/will not upload when you reconnect/i);

    await cdp.send("Storage.overrideQuotaForOrigin", { origin });
    await tap(begin);
    await tapWithControlReveal(page, page.getByRole("button", { name: /end early/i }));
    await tap(page.getByTestId("completion-return-bottom"));
    await expect(begin).toBeVisible();
    await expect(strip).toHaveText("OFFLINE · SAVED PROGRESS");
    expect(mockApiState.sessions).toHaveLength(0);
  } finally {
    await cdp.send("Storage.overrideQuotaForOrigin", { origin });
    await cdp.detach();
  }
});

test("#723 a lost sit stays lost and its warning does not follow the next account", async ({
  page, browserName, ensureLoggedIn, mockApiState,
}) => {
  test.skip(browserName !== "chromium", "Native quota override uses Chromium DevTools Protocol");
  const credentials = await ensureLoggedIn();
  const firstId = mockApiState.user.id;
  const origin = new URL(page.url()).origin;
  const cdp = await page.context().newCDPSession(page);
  const strip = page.getByTestId("offline-indicator");
  try {
    await cdp.send("Storage.overrideQuotaForOrigin", { origin, quotaSize: 1 });
    await tap(page.getByRole("button", { name: "Begin", exact: true }));
    await tapWithControlReveal(page, page.getByRole("button", { name: /end early/i }));
    await expect(page.getByTestId("completion-not-stored")).toBeVisible();
    await tap(page.getByTestId("completion-return-bottom"));
    await expect(page).toHaveURL(/\/app\/progress$/);
    await expect(strip).toHaveText("SIT NOT SAVED");
  } finally {
    await cdp.send("Storage.overrideQuotaForOrigin", { origin });
    await cdp.detach();
  }

  // Restoring quota after leaving completion cannot rescue an unwritten sit.
  await page.context().setOffline(true);
  await page.context().setOffline(false);
  await tap(page.getByRole("button", { name: "settings", exact: true }));
  await expect(page).toHaveURL(/\/app\/settings$/);
  await expect(strip).toHaveText("SIT NOT SAVED");
  expect(mockApiState.sessions).toHaveLength(0);

  // Sign up in place so a page reload cannot accidentally clear the warning.
  await tap(page.getByRole("button", { name: /log out/i }));
  await tap(page.getByRole("button", { name: "sign up" }));
  await page.getByPlaceholder("email").fill("second-" + credentials.email);
  await page.getByPlaceholder("username").fill("next_sitter");
  await page.getByPlaceholder("password").fill(credentials.password);
  await tap(page.getByRole("button", { name: "Begin the journey" }));
  await expect(page.getByRole("button", { name: /log out/i })).toBeVisible();
  expect(mockApiState.user.id).not.toEqual(firstId);
  await expect(strip).toHaveCount(0);
  expect(mockApiState.sessions).toHaveLength(0);
});
