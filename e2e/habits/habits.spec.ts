import { test, expect } from "../fixtures/auth.fixture";
import { expectNoHorizontalOverflow, tap } from "../utils/mobile-helpers";
import { todayLocalIsoDate } from "../../src/lib/sessionCalendar";
import type { Habit, HabitCompletion } from "../../src/lib/habits";

test("habits can be marked, reloaded, edited and archived without changing practice progress", async ({ page, ensureLoggedIn, mockApiState }, testInfo) => {
  const habits: Habit[] = [];
  let completions: HabitCompletion[] = [];
  await page.route("**/api/habits**", async route => {
    const request = route.request();
    const path = new URL(request.url()).pathname;
    if (request.method() === "GET") return route.fulfill({ json: { habits, completions } });
    const body = request.postDataJSON();
    if (request.method() === "POST") {
      const habit = { id: "11111111-1111-4111-8111-111111111111", name: body.name.trim(), color: body.color };
      habits.push(habit);
      return route.fulfill({ status: 201, json: { habit } });
    }
    const id = path.split("/")[3];
    if (request.method() === "PUT") {
      completions = completions.filter(c => c.habitId !== id || c.completionDate !== body.date);
      if (body.completed) completions.push({ habitId: id, completionDate: body.date });
      return route.fulfill({ json: { completed: body.completed } });
    }
    const index = habits.findIndex(h => h.id === id);
    const habit = { ...habits[index], ...body };
    if (body.archived) habits.splice(index, 1);
    else habits[index] = habit;
    return route.fulfill({ json: { habit } });
  });
  await ensureLoggedIn();
  await tap(page.getByRole("button", { name: "Daily habits", exact: true }));
  await expect(page).toHaveURL(/\/app\/habits$/);
  await page.getByLabel("Habit name", { exact: true }).fill("Read");
  await tap(page.getByRole("button", { name: "Add habit", exact: true }));
  const today = todayLocalIsoDate();
  const cell = page.getByRole("button", { name: `Read, ${today}`, exact: true });
  await tap(cell);
  await expect(cell).toHaveAttribute("aria-pressed", "true");
  await expectNoHorizontalOverflow(page);
  await page.screenshot({ path: testInfo.outputPath("habits-calendar.png"), fullPage: true });
  await page.reload();
  await expect(cell).toHaveAttribute("aria-pressed", "true");
  await tap(cell);
  await expect(cell).toHaveAttribute("aria-pressed", "false");
  await tap(page.getByRole("button", { name: "Edit Read", exact: true }));
  await page.getByLabel("Habit name", { exact: true }).fill("Read a chapter");
  await tap(page.getByRole("button", { name: "Save habit", exact: true }));
  await expect(page.getByRole("button", { name: `Read a chapter, ${today}`, exact: true })).toHaveAttribute("aria-pressed", "false");
  page.once("dialog", dialog => dialog.accept());
  await tap(page.getByRole("button", { name: "Archive Read a chapter", exact: true }));
  await expect(page.getByText("No habits yet. Add one below to begin.")).toBeVisible();
  expect(mockApiState.user.currentDay).toBe(1);
  expect(mockApiState.sessions).toEqual([]);
});

test("a refused completion update leaves the day unchanged and offers an error", async ({ page, ensureLoggedIn }) => {
  const habit = { id: "11111111-1111-4111-8111-111111111111", name: "Read", color: "#40d988" };
  await page.route("**/api/habits**", async route => {
    if (route.request().method() === "GET") return route.fulfill({ json: { habits: [habit], completions: [] } });
    return route.fulfill({ status: 503, json: { error: "Could not save this day. Please retry." } });
  });
  await ensureLoggedIn();
  await page.goto("/app/habits");
  const cell = page.getByRole("button", { name: `Read, ${todayLocalIsoDate()}`, exact: true });
  await tap(cell);
  await expect(page.getByRole("alert").filter({ hasText: "Could not save this day" })).toBeVisible();
  await expect(cell).toHaveAttribute("aria-pressed", "false");
  await expect(cell).toBeEnabled();
});
