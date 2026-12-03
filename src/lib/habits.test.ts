import { describe, expect, test } from "vitest";
import { habitDays } from "./habits";

describe("five-week habit window", () => {
  test("includes today and crosses year and leap-day boundaries without duplicate dates", () => {
    for (const [end, first] of [["2026-01-02", "2025-11-29"], ["2024-03-01", "2024-01-27"]]) {
      const days = habitDays(end);
      expect(days).toHaveLength(35);
      expect(new Set(days).size).toBe(35);
      expect(days[0]).toBe(first);
      expect(days.at(-1)).toBe(end);
    }
    expect(habitDays("2024-03-01")).toContain("2024-02-29");
    expect(() => habitDays("2026-02-29")).toThrow();
  });
});
