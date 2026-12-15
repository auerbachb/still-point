import type { Page } from "@playwright/test";
import { test, expect } from "../fixtures/auth.fixture";
import { tap, tapWithControlReveal } from "../utils/mobile-helpers";
import { STUB_WAKE_LOCK, wakeState } from "../utils/wake-lock";
import { durationForDay } from "../../src/lib/constants";

// Observe real Web Audio starts in a running context. An oscillator records its
// frequency, a decoded voice buffer records "voice". The silent one-sample
// unlock is excluded. This cannot say how a device's speaker sounds.
type CueWindow = Window & { cueStarts: (number | "voice")[] };

function observeAudio() {
  const events = (window as unknown as CueWindow).cueStarts = [] as CueWindow["cueStarts"];
  const startTone = OscillatorNode.prototype.start;
  OscillatorNode.prototype.start = function (when) {
    startTone.call(this, when);
    if (this.context.state === "running") events.push(this.frequency.value);
  };
  const startBuffer = AudioBufferSourceNode.prototype.start;
  AudioBufferSourceNode.prototype.start = function (...args: Parameters<typeof startBuffer>) {
    startBuffer.apply(this, args);
    if (this.context.state === "running" && this.buffer && this.buffer.length > 1) events.push("voice");
  };
}

function starts(page: Page) {
  return page.evaluate(() => (window as unknown as CueWindow).cueStarts);
}

test("#900 focus is silent across the minute boundary and plays one ending while releasing the wake lock", async ({
  page, ensureLoggedIn, mockApiState,
}) => {
  await page.setViewportSize({ width: 375, height: 667 });
  await page.addInitScript(observeAudio);
  await page.addInitScript(STUB_WAKE_LOCK);
  await ensureLoggedIn();
  Object.assign(mockApiState.user, { focusActivityDay: 2 });
  await page.reload();
  await tap(page.getByRole("button", { name: /focus activity.*2 min/i }));
  const start = Date.now();
  await page.clock.setFixedTime(start);
  await tap(page.getByTestId("focus-activity-option-reading"));
  const timer = page.getByTestId("focus-remaining");
  await expect(timer).toHaveText("2:00");
  const locksHeld = async () => {
    const { requests, releases } = await wakeState(page);
    return requests.length - releases;
  };
  await expect.poll(locksHeld).toBe(1);
  for (const [second, digits] of [[1, "1:59"], [60, "1:00"], [119, "0:01"]] as const) {
    await page.clock.setFixedTime(start + second * 1000);
    await expect(timer).toHaveText(digits);
    expect(await starts(page)).toEqual([]);
    expect(await locksHeld()).toBe(1);
  }
  await page.clock.setFixedTime(start + 120_000);
  await expect.poll(() => starts(page)).toEqual([528, 660]);
  await expect.poll(locksHeld).toBe(0);
});

test("#681 re-enabling tick, chime, voice and end during one sit starts each cue at its next boundary", async ({
  page, ensureLoggedIn, mockApiState,
}) => {
  await page.addInitScript(observeAudio);
  await ensureLoggedIn();
  mockApiState.user.currentDay = 8;
  const duration = durationForDay(mockApiState.user.currentDay);
  await page.reload();
  await page.evaluate(() => {
    localStorage.setItem("stillpoint_sound_prefs", JSON.stringify({
      tick: false, haptics: true, voiceCountdown: false, chime: false, completion: false, hapticInterval: "minute",
    }));
  });
  const start = Date.now();
  await page.clock.setFixedTime(start);
  const jump = (elapsed: number) => page.clock.setFixedTime(start + elapsed * 1000);
  await tap(page.getByRole("button", { name: "Begin", exact: true }));
  const cue = (mode: string) => page.getByTestId("session.cueMode." + mode);
  await expect(cue("haptic")).toHaveAttribute("aria-checked", "true");
  // Strict Mode remounts the clock effect and seeds second zero as consumed.
  // Advance one silent second before the switch so the next tick is due in
  // both development and production, regardless of that initial seed.
  await jump(1);
  await expect(page.locator("[data-session-timer-digits]")).toHaveText("2:09");
  expect(await starts(page)).toEqual([]);
  await tapWithControlReveal(page, cue("tick"));
  await expect(cue("tick")).toHaveAttribute("aria-checked", "true");
  await expect.poll(() => starts(page)).toEqual([800]);
  await jump(2);
  await expect.poll(() => starts(page)).toEqual([800, 800]);
  for (const label of ["chime", "end"]) {
    const button = page.locator(`[data-sound-toggle="${label}"]`);
    await expect(button).toHaveAttribute("aria-pressed", "false");
    await tapWithControlReveal(page, button);
    await expect(button).toHaveAttribute("aria-pressed", "true");
  }
  await jump(60);
  await expect.poll(() => starts(page)).toEqual([800, 800, 800, 880, 2376]);
  await tapWithControlReveal(page, cue("voice"));
  await jump(duration - 5);
  await expect.poll(() => starts(page)).toContain("voice");
  await tapWithControlReveal(page, cue("haptic"));
  await expect(cue("haptic")).toHaveAttribute("aria-checked", "true");
  await tapWithControlReveal(page, cue("voice"));
  await jump(duration - 4);
  await expect.poll(() => starts(page)).toEqual([800, 800, 800, 880, 2376, "voice", "voice"]);
  await jump(duration);
  await expect.poll(() => starts(page)).toEqual([800, 800, 800, 880, 2376, "voice", "voice", 528, 660]);
});
