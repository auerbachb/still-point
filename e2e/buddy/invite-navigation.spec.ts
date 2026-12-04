import type { Page } from "@playwright/test";
import { test, expect, type MockApiState } from "../fixtures/auth.fixture";
import { tap, tapWithControlReveal } from "../utils/mobile-helpers";

// Synthetic owned session, without video or external services.
async function installBuddyJoin(page: Page, mockApiState: MockApiState) {
  let joins = 0;
  await page.route("**/api/buddy/sessions/join", route => {
    joins += 1;
    expect(route.request().postDataJSON()).toEqual({ token: "synthetic-invite" });
    return route.fulfill({ json: { sessionId: "audio-check" } });
  });
  await page.route("**/api/buddy/sessions/audio-check", route => {
    const now = Date.now();
    return route.fulfill({ json: { snapshot: {
      id: "audio-check", state: "active", revision: 1, durationSeconds: 600,
      scheduledStartAt: null, startedAt: new Date(now - 1000).toISOString(),
      serverNow: new Date(now).toISOString(), endsAt: new Date(now + 599000).toISOString(),
      elapsedSeconds: 1, remainingSeconds: 599, dailyRoomUrl: null,
      hostUserId: mockApiState.user.id, isHost: true,
      participants: [{ userId: mockApiState.user.id, username: "audio-check", isHost: true,
        ready: true, joinedAt: new Date(now).toISOString(), leftAt: null, connected: true, participantCompletedAt: null }],
    } } });
  });
  return () => joins;
}

for (const path of ["/app", "/app/progress", "/app/buddy"]) {
  test(`invite link from ${path} opens the joined room`, async ({ page, ensureLoggedIn, mockApiState }) => {
    await ensureLoggedIn();
    const joins = await installBuddyJoin(page, mockApiState);
    await page.goto(`${path}?buddy=synthetic-invite`);
    await expect(page.getByRole("heading", { name: "Shared session" })).toBeVisible();
    await expect(page.getByTestId("buddySession.cueMode.tick")).toBeVisible();
    await expect(page).toHaveURL(/\/app\/buddy$/);
    expect(joins()).toBe(1);
  });
}

for (const path of ["/app", "/app/progress"]) {
for (const session of ["standard", "quick"]) {
test(`${session} sit link from ${path} retains its invite through completion`, async ({ page, ensureLoggedIn, mockApiState }) => {
  await ensureLoggedIn();
  const joins = await installBuddyJoin(page, mockApiState);
  await page.goto(`${path}?session=${session}&buddy=synthetic-invite`);
  await expect(page.locator("[data-session-timer-digits]")).toBeVisible();
  expect(joins()).toBe(0);
  await tapWithControlReveal(page, page.getByRole("button", { name: /end early/i }));
  const finish = page.getByTestId("completion-return-bottom");
  await expect(finish).toBeVisible();
  expect(joins()).toBe(0);
  await tap(finish);
  await expect(page.getByRole("heading", { name: "Shared session" })).toBeVisible();
  await expect(page).toHaveURL(/\/app\/buddy$/);
  expect(joins()).toBe(1);
});

}
}

for (const session of ["standard", "quick"]) {
  test(`root ${session} sit link starts without a Buddy invite`, async ({ page, ensureLoggedIn }) => {
    await ensureLoggedIn();
    await page.goto(`/app?session=${session}`);
    await expect(page.locator("[data-session-timer-digits]")).toBeVisible();
    await expect(page).toHaveURL(/\/app\/progress$/);
    await expect(page.getByRole("heading", { name: "Shared session" })).toHaveCount(0);
  });
}
