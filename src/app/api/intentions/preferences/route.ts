import { NextRequest, NextResponse } from "next/server";
import { db } from "@/db";
import { intentionPreferences } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler } from "@/lib/api/withApiHandler";
import { intentionPreferenceInput } from "@/lib/intentions";
import { ownedIntention, loadIntentionState } from "@/lib/intention-store";

export const PUT = withApiHandler("Save intention preferences", async (request: NextRequest) => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const preferences = intentionPreferenceInput(await request.json().catch(() => null));
  if (!preferences) return NextResponse.json({ error: "Select an intention and use a morning hour of 06:00 or later, followed by evening and stop hours in a valid timezone" }, { status: 400 });
  if (preferences.activeIntentionId && !await ownedIntention(auth.user.userId, preferences.activeIntentionId)) return NextResponse.json({ error: "Intention not found" }, { status: 404 });
  if (preferences.remindersEnabled) {
    const state = await loadIntentionState(auth.user.userId);
    if (!state.pushEnabled && !(state.telegramConnected && state.telegramConfigured)) return NextResponse.json({ error: "Enable push notifications or connect Telegram before turning on reminders" }, { status: 400 });
  }
  await db.insert(intentionPreferences).values({ userId: auth.user.userId, ...preferences }).onConflictDoUpdate({ target: intentionPreferences.userId, set: preferences });
  return NextResponse.json({ preferences });
}, { logError: label => console.error(`${label} failed`) });
