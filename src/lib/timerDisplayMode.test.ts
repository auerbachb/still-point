/** @vitest-environment jsdom */
import fixtures from "../../shared/test-fixtures/timerDisplayModes.json";
import { beforeEach, expect, test } from "vitest";
import { loadDisplayPrefs } from "./displayPrefs";
import { timerFillFraction, TIMER_DISPLAY_MODES, type TimerDisplayMode, TIMER_DISPLAY_MODE_KEY, loadTimerDisplayMode, saveTimerDisplayMode, resolvedTimerDisplayMode } from "./timerDisplayMode";
beforeEach(() => localStorage.clear());
test("migrates legacy choices without losing other component or scene preferences", () => {
  for (const [prefs, expected] of [
    [{ showTimer: true, showBlockGrid: true }, "number-blocks"],
    [{ showTimer: true, showBlockGrid: false }, "number"],
    [{ showTimer: false, showBlockGrid: true }, "blocks"],
    [{ showTimer: false, showBlockGrid: false }, "number"],
    [{ sandAnimation: true, sandScene: "toad", showMindStateBar: false }, "carrier"],
  ] as const) {
    localStorage.setItem("stillpoint_display_prefs", JSON.stringify(prefs));
    expect(loadTimerDisplayMode()).toBe(expected);
    expect(JSON.parse(localStorage.getItem("stillpoint_display_prefs")!)).toEqual(prefs);
  }
});
test("unknown modes and versions fall back without overwriting their records", () => {
  for (const raw of ['{"version":2,"mode":"future"}', '{"version":1,"mode":"future"}', 'invalid']) {
    localStorage.setItem(TIMER_DISPLAY_MODE_KEY, raw);
    expect(loadTimerDisplayMode()).toBe("number-blocks");
    expect(localStorage.getItem(TIMER_DISPLAY_MODE_KEY)).toBe(raw);
  }
});
test("explicit choice persists and preserves unrelated preferences", () => {
  localStorage.setItem("stillpoint_display_prefs", JSON.stringify({ sandScene: "toad", showMindStateBar: false }));
  saveTimerDisplayMode("blocks");
  expect(loadTimerDisplayMode()).toBe("blocks");
  expect(loadDisplayPrefs()).toMatchObject({ sandScene: "toad", showMindStateBar: false });
  expect(JSON.parse(localStorage.getItem(TIMER_DISPLAY_MODE_KEY)!)).toEqual({ version: 1, mode: "blocks" });
});
test("minimal and unsupported buddy contexts resolve without replacing the saved choice", () => {
  saveTimerDisplayMode("carrier");
  expect(resolvedTimerDisplayMode(loadTimerDisplayMode(), false, true)).toBe("number-blocks");
  expect(resolvedTimerDisplayMode(loadTimerDisplayMode(), true, false)).toBe("number");
  expect(loadTimerDisplayMode()).toBe("carrier");
});

test("descriptors and context fallbacks match the shared native fixture", () => {
  expect(TIMER_DISPLAY_MODES.map(mode => mode.id)).toEqual(fixtures.ids);
  for (const c of fixtures.fallbacks) expect(resolvedTimerDisplayMode(c.mode as TimerDisplayMode, c.minimal, c.buddy)).toBe(c.expected);
});

test("ambient fill follows shared progress cases and ignores invalid numeric inputs", () => {
  for (const c of fixtures.progress) expect(timerFillFraction(c.elapsed, c.total)).toBe(c.expected);
  expect(timerFillFraction(NaN, 480)).toBe(0);
  expect(timerFillFraction(20, Infinity)).toBe(0);
});
