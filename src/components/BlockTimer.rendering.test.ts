/** @vitest-environment jsdom */
import { act } from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  advance,
  blockLabels,
  digits,
  mount,
  resetBlockTimerHarness,
  teardownBlockTimerHarness,
} from "@/lib/testing/blockTimerHarness";

/**
 * #732 / #1143 — what the timer draws: the block grid, the digits, and the
 * show/hide toggle.
 *
 * Harness and conventions: `src/lib/testing/blockTimerHarness.ts`.
 */

// The fake audio boundary, shared with the harness (#1143): see `blockTimerAudio.ts`.
vi.mock("@/lib/audio", async (importOriginal) => {
  const { mockAudio } = await import("@/lib/testing/blockTimerAudio");
  return mockAudio(await importOriginal<typeof import("@/lib/audio")>());
});

beforeEach(resetBlockTimerHarness);
afterEach(teardownBlockTimerHarness);

describe("BlockTimer rendering", () => {
  it("draws minute blocks then the final minute in ten-second blocks", async () => {
    const { container } = await mount({ totalSeconds: 130, isActive: false });

    expect(digits(container).textContent).toBe("2:10");
    expect(blockLabels(container)).toEqual(["1m", "2m", "10s"]);
    expect(container.textContent).toContain("final minute");
  });

  it("draws a short sit as ten-second blocks only", async () => {
    const { container } = await mount({ totalSeconds: 60, isActive: false });

    expect(blockLabels(container)).toEqual(["10s", "20s", "30s", "40s", "50s", "60s"]);
    expect(container.textContent).not.toContain("final minute");
  });

  it("counts the digits down as the sit runs", async () => {
    const { container } = await mount({ totalSeconds: 130, soundPrefs: undefined });

    await advance(61_000);

    expect(digits(container).textContent).toBe("1:09");
  });

  it("hides and shows the digits and remembers the choice", async () => {
    const { container } = await mount({ totalSeconds: 130, isActive: false });
    const toggle = container.querySelector("button");
    if (!(toggle instanceof HTMLButtonElement)) throw new Error("missing toggle");

    expect(toggle.getAttribute("aria-label")).toBe("Hide numerical timer");
    await act(async () => {
      toggle.click();
    });

    expect(toggle.getAttribute("aria-label")).toBe("Show numerical timer");
    expect(digits(container).getAttribute("aria-hidden")).toBe("true");
    expect(JSON.parse(localStorage.getItem("stillpoint_display_prefs") ?? "{}")).toMatchObject({ showTimer: false, sandAnimation: false });
  });

  it("swaps the digits for the sand carrier, keeps the time for assistive tech, and remembers the choice", async () => {
    const { container } = await mount({ totalSeconds: 130, isActive: false });
    const sandToggle = container.querySelector('button[aria-label="Show sand animation"]');
    if (!(sandToggle instanceof HTMLButtonElement)) throw new Error("missing sand toggle");

    await act(async () => {
      sandToggle.click();
    });

    expect(container.querySelector("[data-session-timer-digits]")).toBeNull();
    expect(container.querySelector("[data-session-timer-sand]")?.textContent).toContain("2 minutes 10 seconds remaining");
    expect(JSON.parse(localStorage.getItem("stillpoint_display_prefs") ?? "{}")).toMatchObject({ showTimer: true, sandAnimation: true });
  });

  it("returning from the sand view to digits shows them even if they were hidden", async () => {
    localStorage.setItem("stillpoint_display_prefs", JSON.stringify({ showTimer: false, sandAnimation: false }));
    const { container } = await mount({ totalSeconds: 130, isActive: false });
    const sandToggle = container.querySelector('button[aria-label="Show sand animation"]');
    if (!(sandToggle instanceof HTMLButtonElement)) throw new Error("missing sand toggle");

    await act(async () => {
      sandToggle.click();
    });
    const digitsToggle = container.querySelector('button[aria-label="Show numerical timer"]');
    if (!(digitsToggle instanceof HTMLButtonElement)) throw new Error("missing digits toggle");
    await act(async () => {
      digitsToggle.click();
    });

    expect(digits(container).getAttribute("aria-hidden")).toBe("false");
    expect(JSON.parse(localStorage.getItem("stillpoint_display_prefs") ?? "{}")).toMatchObject({ showTimer: true, sandAnimation: false });
  });

  it("changes the scene without changing the clock and restores the saved choice", async () => {
    localStorage.setItem("stillpoint_display_prefs", JSON.stringify({ sandAnimation: true, sandScene: "toad" }));
    const { container } = await mount({ totalSeconds: 130, isActive: false });
    expect(container.querySelector("[data-timer-scene]")?.getAttribute("data-timer-scene")).toBe("toad");
    const picker = container.querySelector('select[aria-label="Timer scene"]') as HTMLSelectElement;
    await act(async () => {
      picker.value = "sand";
      picker.dispatchEvent(new Event("change", { bubbles: true }));
    });
    expect(container.querySelector("[data-timer-scene]")?.getAttribute("data-timer-scene")).toBe("sand");
    expect(container.querySelector("[data-session-timer-sand]")?.textContent).toContain("2 minutes 10 seconds remaining");
    expect(JSON.parse(localStorage.getItem("stillpoint_display_prefs") ?? "{}").sandScene).toBe("sand");
  });

  it("keeps server-synced buddy timers numeric despite a saved toad choice", async () => {
    localStorage.setItem("stillpoint_display_prefs", JSON.stringify({ sandAnimation: true, sandScene: "toad", showBlockGrid: false }));
    const { container } = await mount({ totalSeconds: 130, isActive: false, controlledElapsed: 10 });
    expect(digits(container).textContent).toBe("2:00");
    expect(container.querySelector('button[aria-label="Hide numerical timer"]')).toBeNull();
    expect(blockLabels(container)).toEqual([]);
    expect(container.querySelector("[data-timer-scene]")).toBeNull();
    expect(container.querySelector('select[aria-label="Timer scene"]')).toBeNull();
  });

  it("switches static modes without resetting elapsed time", async () => {
    const { container } = await mount({ totalSeconds: 130 });
    await advance(30_000);
    const picker = container.querySelector('select[aria-label="Timer display"]') as HTMLSelectElement;
    await act(async () => {
      picker.value = "blocks";
      picker.dispatchEvent(new Event("change", { bubbles: true }));
    });
    expect(digits(container).textContent).toBe("1:40");
    expect(digits(container).getAttribute("aria-hidden")).toBe("true");
    expect(container.querySelector("[data-session-timer-accessible]")?.textContent).toContain("1 minute 40 seconds remaining");
    expect(blockLabels(container).length).toBeGreaterThan(0);
    await act(async () => {
      picker.value = "number";
      picker.dispatchEvent(new Event("change", { bubbles: true }));
    });
    expect(digits(container).textContent).toBe("1:40");
    expect(digits(container).getAttribute("aria-hidden")).toBe("false");
    expect(blockLabels(container)).toEqual([]);
    await advance(1000);
    expect(digits(container).textContent).toBe("1:39");
  });

  it("does not rewrite saved display choices when a future mode falls back or minimal view changes", async () => {
    const legacy = JSON.stringify({ showTimer: false, sandAnimation: true, sandScene: "toad", showBlockGrid: false });
    const future = JSON.stringify({ version: 2, mode: "future-shape" });
    localStorage.setItem("stillpoint_display_prefs", legacy);
    localStorage.setItem("stillpoint_timer_display_mode", future);
    const { rerender } = await mount({ totalSeconds: 130, isActive: false });
    expect(localStorage.getItem("stillpoint_display_prefs")).toBe(legacy);
    await rerender({ minimal: true });
    await rerender({ minimal: false });
    expect(localStorage.getItem("stillpoint_display_prefs")).toBe(legacy);
    expect(localStorage.getItem("stillpoint_timer_display_mode")).toBe(future);
  });

  it("renders only the digits in minimal view, even with the digits hidden", async () => {
    localStorage.setItem("stillpoint_display_prefs", JSON.stringify({ showTimer: false }));
    const { container } = await mount({ totalSeconds: 130, isActive: false, minimal: true });

    expect(container.querySelector("button")).toBeNull();
    expect(blockLabels(container)).toEqual([]);
    expect(digits(container).getAttribute("aria-hidden")).toBe("false");
    expect(container.textContent).not.toContain("final minute");
  });
});
