import { describe, expect, test } from "vitest";
import { DEFAULT_INTENTION_PREFERENCES as prefs, dueIntentionPeriods, intentionReminderBody, intentionPreferenceInput } from "./intentions";

describe("split intention reminders", () => {
  test("morning/evening track mapping follows the user's long-session period", () => {
    const am = { dualTrackEnabled: true, longSessionPeriod: "am" };
    const pm = { dualTrackEnabled: true, longSessionPeriod: "pm" };
    const primary = [{ completed: true, sessionType: "standard", track: "primary" }];
    expect(dueIntentionPeriods(am, [], 11, prefs)).toEqual([]);
    expect(dueIntentionPeriods(am, [], 12, prefs)).toEqual(["morning"]);
    expect(dueIntentionPeriods(am, primary, 19, prefs)).toEqual(["evening"]);
    expect(dueIntentionPeriods(pm, primary, 19, prefs)).toEqual(["morning"]);
    expect(dueIntentionPeriods(am, [], 22, prefs)).toEqual([]);
    expect(dueIntentionPeriods({ ...pm, dualTrackEnabled: false }, [], 12, prefs)).toEqual([]);
    expect(dueIntentionPeriods({ ...pm, dualTrackEnabled: false }, [], 19, prefs)).toEqual(["evening"]);
  });
  test("copy stays bounded and does not invent research or medical claims", () => {
    const body = intentionReminderBody("Build self-control", ["morning", "evening"], "x".repeat(1000));
    expect(body).toContain("morning and evening sits are still waiting");
    expect(body.length).toBeLessThan(320);
    expect(body).not.toContain("research");
    expect(intentionPreferenceInput({ ...prefs, activeIntentionId: null, remindersEnabled: true })).toBeNull();
    expect(intentionPreferenceInput({ ...prefs, morningHour: 5 })).toBeNull();
  });
});
