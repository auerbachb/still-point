import type { Page } from "@playwright/test";
import { test, expect } from "../fixtures/auth.fixture";
import { tap, tapWithControlReveal, expectNoHorizontalOverflow } from "../utils/mobile-helpers";
import { DEFAULT_INTENTION_PREFERENCES, type IntentionState } from "../../src/lib/intentions";

function emptyState(): IntentionState {
  return { intentions: [], selected: null, preferences: { ...DEFAULT_INTENTION_PREFERENCES }, hasPreferences: false, notes: [], pushEnabled: true, telegramConfigured: false, telegramConnected: false };
}
const sample = { id: "11111111-1111-4111-8111-111111111111", title: "Build self-control", details: "Pause before acting on an impulse.", archived: false };

async function api(page: Page, state: IntentionState) {
  await page.route("**/api/intentions**", async route => {
    const request = route.request();
    const pathname = new URL(request.url()).pathname;
    if (request.method() === "GET") return route.fulfill({ json: pathname.endsWith("/active") ? { selected: state.selected, useNoteInReminders: state.preferences.useNoteInReminders } : state });
    const body = request.postDataJSON();
    if (pathname.endsWith("/preferences")) {
      state.preferences = body;
      state.hasPreferences = true;
      state.selected = state.intentions.find(i => i.id === body.activeIntentionId && !i.archived) ?? null;
      return route.fulfill({ json: { preferences: state.preferences } });
    }
    const id = pathname.split("/")[3];
    if (pathname.endsWith("/notes")) {
      const note = { id: `note-${state.notes.length + 1}`, intentionId: id, body: body.body.trim(), createdAt: new Date().toISOString() };
      state.notes.unshift(note);
      return route.fulfill({ status: 201, json: { note } });
    }
    if (request.method() === "POST") {
      const intention = { id: sample.id, ...body, archived: false };
      state.intentions.push(intention);
      return route.fulfill({ status: 201, json: { intention } });
    }
    const index = state.intentions.findIndex(i => i.id === id);
    const intention = { ...state.intentions[index], ...body };
    state.intentions[index] = intention;
    if (state.selected?.id === id) {
      state.selected = intention.archived ? null : intention;
      if (intention.archived) { state.preferences.activeIntentionId = null; state.preferences.remindersEnabled = false; }
    }
    return route.fulfill({ json: { intention } });
  });
}

test("create/select an intention, enable reminders, and save a pre-session note", async ({ page, ensureLoggedIn }, testInfo) => {
  const state = emptyState();
  await api(page, state);
  await ensureLoggedIn();
  await tap(page.getByRole("button", { name: "Intentions", exact: true }));
  await page.getByLabel("Intention title", { exact: true }).fill(sample.title);
  await page.getByLabel("Why this matters", { exact: true }).fill(sample.details);
  await tap(page.getByRole("button", { name: "Add intention", exact: true }));
  await tap(page.getByRole("button", { name: `Use ${sample.title} on Home`, exact: true }));
  await expect(page.getByText("Selected for Home", { exact: true })).toBeVisible();
  await page.getByLabel("Send intention reminders", { exact: true }).check();
  await page.getByLabel(/Include my latest intention note/).check();
  await page.getByLabel("Time zone", { exact: true }).fill("America/New_York");
  await tap(page.getByRole("button", { name: "Save reminder settings", exact: true }));
  await expect(page.getByText("Reminder settings saved.", { exact: true })).toBeVisible();
  expect(state.preferences).toMatchObject({ remindersEnabled: true, useNoteInReminders: true, morningHour: 12, eveningHour: 19, stopHour: 22, tz: "America/New_York" });
  await expectNoHorizontalOverflow(page);
  await page.goto("/app/progress");
  await expect(page.getByRole("complementary", { name: "Your intention" })).toContainText(sample.title);
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  const dialog = page.getByRole("dialog", { name: sample.title, exact: true });
  await expect(dialog).toBeVisible();
  await expect(dialog).toContainText(sample.details);
  await expect(dialog).toContainText("You opted to include your latest note in reminders");
  await dialog.getByLabel("Add an intention note (optional)", { exact: true }).fill("I want to pause before snapping.");
  const box = await dialog.boundingBox();
  const viewport = page.viewportSize()!;
  expect(box).not.toBeNull();
  expect(box!.x).toBeGreaterThanOrEqual(15);
  expect(box!.y).toBeGreaterThanOrEqual(15);
  expect(box!.x + box!.width).toBeLessThanOrEqual(viewport.width - 15);
  expect(box!.y + box!.height).toBeLessThanOrEqual(viewport.height - 15);
  await page.screenshot({ path: testInfo.outputPath("intention-before-sit.png") });
  await tap(dialog.getByRole("button", { name: "Save note and begin", exact: true }));
  await expect(page.locator("[data-session-timer-digits]")).toBeVisible();
  expect(state.notes[0].body).toBe("I want to pause before snapping.");
  await tapWithControlReveal(page, page.getByRole("button", { name: /end early/i }));
  await page.goto("/app/intentions");
  await expect(page.getByRole("checkbox", { name: "Send intention reminders", exact: true })).toBeChecked();
  await expect(page.getByText("I want to pause before snapping.", { exact: true })).toBeVisible();
});

test("a refused note remains editable and the user can explicitly begin without saving", async ({ page, ensureLoggedIn }) => {
  const state = emptyState();
  state.intentions = [sample]; state.selected = sample; state.preferences.activeIntentionId = sample.id;
  await api(page, state);
  await page.route("**/api/intentions/*/notes", route => route.fulfill({ status: 503, json: { error: "Unavailable" } }));
  await ensureLoggedIn();
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  const dialog = page.getByRole("dialog", { name: sample.title, exact: true });
  await dialog.getByLabel("Add an intention note (optional)", { exact: true }).fill("Keep this draft.");
  await tap(dialog.getByRole("button", { name: "Save note and begin", exact: true }));
  await expect(dialog.getByRole("alert")).toContainText("This note was not saved");
  await expect(dialog.getByRole("textbox")).toHaveValue("Keep this draft.");
  await expect(page.locator("[data-session-timer-digits]")).toHaveCount(0);
  await tap(dialog.getByRole("button", { name: "Begin without saving note", exact: true }));
  await expect(page.locator("[data-session-timer-digits]")).toBeVisible();
  expect(state.notes).toEqual([]);
});

test("a late note response cannot start a sit after another account is adopted", async ({ page, ensureLoggedIn, mockApiState }) => {
  const state = emptyState(); state.intentions = [sample]; state.selected = sample;
  await api(page, state);
  let owner = mockApiState.user.id;
  await page.route("**/api/intentions/active", route => route.fulfill({ json: { selected: mockApiState.user.id === owner ? sample : null, useNoteInReminders: false } }));
  let entered!: () => void;
  let release!: () => void;
  const requested = new Promise<void>(resolve => { entered = resolve; });
  const held = new Promise<void>(resolve => { release = resolve; });
  await page.route("**/api/intentions/*/notes", async route => {
    entered();
    await held;
    return route.fulfill({ status: 201, json: { note: { id: "old-note" } } });
  });
  await ensureLoggedIn();
  owner = mockApiState.user.id;
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  const dialog = page.getByRole("dialog", { name: sample.title, exact: true });
  await dialog.getByRole("textbox").fill("Old account note");
  await tap(dialog.getByRole("button", { name: "Save note and begin", exact: true }));
  await requested;
  mockApiState.user = { ...mockApiState.user, id: "second-account", username: "second_account", email: "second@stillpoint.test" };
  // The production worker-message path triggers an authoritative user refresh.
  await page.evaluate(() => navigator.serviceWorker.dispatchEvent(new MessageEvent("message", { data: { type: "flush-offline-session-queue", sessionSynced: true } })));
  await expect(page.getByText(/second_account/)).toBeVisible();
  await expect(page.getByRole("dialog")).toHaveCount(0);
  const response = page.waitForResponse(r => r.url().endsWith("/notes"));
  release();
  await response;
  await page.evaluate(() => new Promise<void>(resolve => requestAnimationFrame(() => resolve())));
  await expect(page.locator("[data-session-timer-digits]")).toHaveCount(0);
  await expect(page.getByRole("button", { name: "Begin", exact: true })).toBeVisible();
  await expect(page.getByRole("complementary", { name: "Your intention" })).toHaveCount(0);
});
