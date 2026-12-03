import { test, expect } from "../fixtures/auth.fixture";
import { expectNoHorizontalOverflow } from "../utils/mobile-helpers";
const notes = [
  { id: "11111111-1111-4111-8111-111111111111", sessionId: "sit", dayNumber: 2, timeInSession: -1, text: "I keep planning tomorrow during my sit." },
  { id: "22222222-2222-4222-8222-222222222222", sessionId: "sit", dayNumber: 1, timeInSession: 10, text: "A private note I did not select." },
];
const insight = { summary: "Planning appears in the selected note.", themes: [{ title: "Plans", observation: "You may notice thoughts about tomorrow.", noteRefs: [1] }], reflectionQuestion: "What felt most present?" };
const status = { configured: true, provider: "gemini", providerLabel: "Google Gemini", remaining: 3, resetAt: "2026-12-05T00:00:00.000Z" };

test("only explicitly selected notes are sent after one-request consent", async ({ page, ensureLoggedIn, mockApiState }, testInfo) => {
  await ensureLoggedIn(); mockApiState.thoughts = notes;
  let calls = 0;
  let posted: unknown;
  await page.route("**/api/journal/insights", async route => {
    if (route.request().method() === "GET") return route.fulfill({ json: status });
    calls++; posted = route.request().postDataJSON();
    return route.fulfill({ json: { insight, provider: "gemini", thoughtIds: [notes[0].id], remaining: 2, resetAt: status.resetAt } });
  });
  await page.goto("/app/journal");
  await page.getByRole("button", { name: "Explore journal themes", exact: true }).click();
  const panel = page.getByRole("region", { name: "Journal reflections" });
  const create = panel.getByRole("button", { name: "Create reflection", exact: true });
  await expect(create).toBeDisabled();
  expect(calls).toBe(0);
  await panel.getByLabel(/Day 2.*I keep planning tomorrow/).check();
  await expect(create).toBeDisabled();
  await panel.getByLabel("Send these 1 selected notes to Google Gemini for this reflection.", { exact: true }).check();
  await create.click();
  await expect(panel.getByRole("article", { name: "Your journal reflection" })).toBeVisible();
  await expect(panel.getByRole("article", { name: "Your journal reflection" })).toBeInViewport();
  await expect(panel.getByRole("article", { name: "Your journal reflection" })).toBeFocused();
  expect(posted).toEqual({ consent: true, provider: "gemini", thoughtIds: [notes[0].id] });
  expect(JSON.stringify(posted)).not.toContain(notes[1].text);
  await expect(panel.getByLabel("Send these 1 selected notes to Google Gemini for this reflection.", { exact: true })).not.toBeChecked();
  await panel.getByText("Source notes 1", { exact: true }).click();
  await expect(panel.getByRole("blockquote")).toContainText(notes[0].text);
  await expect(panel.getByRole("article")).not.toContainText(notes[1].text);
  await expectNoHorizontalOverflow(page);
  await page.screenshot({ path: testInfo.outputPath("journal-reflection.png"), fullPage: true });
  expect(calls).toBe(1);
});

test("a changed provider requires fresh consent before another request", async ({ page, ensureLoggedIn, mockApiState }) => {
  await ensureLoggedIn(); mockApiState.thoughts = notes;
  let changed = false;
  await page.route("**/api/journal/insights", async route => {
    if (route.request().method() === "GET") return route.fulfill({ json: changed ? { ...status, provider: "openai", providerLabel: "OpenAI" } : status });
    changed = true;
    return route.fulfill({ status: 409, json: { error: "The reflection provider changed. Refresh and review before sending notes" } });
  });
  await page.goto("/app/journal");
  await page.getByRole("button", { name: "Explore journal themes" }).click();
  const panel = page.getByRole("region", { name: "Journal reflections" });
  await panel.getByLabel(/Day 2.*I keep planning tomorrow/).check();
  await panel.getByLabel("Send these 1 selected notes to Google Gemini for this reflection.", { exact: true }).check();
  await panel.getByRole("button", { name: "Create reflection" }).click();
  await expect(panel.getByRole("alert")).toContainText("provider changed");
  await expect(panel.getByLabel("Send these 1 selected notes to OpenAI for this reflection.", { exact: true })).not.toBeChecked();
  await expect(panel.getByRole("button", { name: "Create reflection" })).toBeDisabled();
});

test("a late reflection cannot appear after account adoption", async ({ page, ensureLoggedIn, mockApiState }) => {
  await ensureLoggedIn(); mockApiState.thoughts = notes;
  let entered!: () => void; let release!: () => void;
  const started = new Promise<void>(resolve => { entered = resolve; });
  const gate = new Promise<void>(resolve => { release = resolve; });
  await page.route("**/api/journal/insights", async route => {
    if (route.request().method() === "GET") return route.fulfill({ json: status });
    entered(); await gate;
    await route.fulfill({ json: { insight, provider: "gemini", thoughtIds: [notes[0].id], remaining: 2, resetAt: status.resetAt } }).catch(() => {});
  });
  await page.goto("/app/journal");
  await page.getByRole("button", { name: "Explore journal themes" }).click();
  const panel = page.getByRole("region", { name: "Journal reflections" });
  await panel.getByLabel(/Day 2.*I keep planning tomorrow/).check();
  await panel.getByLabel("Send these 1 selected notes to Google Gemini for this reflection.", { exact: true }).check();
  await panel.getByRole("button", { name: "Create reflection" }).click();
  await started;
  mockApiState.user = { ...mockApiState.user, id: "insights-second-account", username: "insights_second", email: "insights-second@stillpoint.test" };
  mockApiState.thoughts = [];
  await page.evaluate(() => navigator.serviceWorker.dispatchEvent(new MessageEvent("message", { data: { type: "flush-offline-session-queue", sessionSynced: true } })));
  await expect.poll(() => page.evaluate(() => JSON.parse(localStorage.getItem("stillpoint_cached_user_v1") ?? "null")?.id)).toBe("insights-second-account");
  release();
  await expect(page.getByText("No thoughts captured yet. Complete a session to begin.")).toBeVisible();
  await expect(page.getByRole("article", { name: "Your journal reflection" })).toHaveCount(0);
  await expect(page.getByText(notes[0].text, { exact: true })).toHaveCount(0);
});
