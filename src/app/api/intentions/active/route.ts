import { NextResponse } from "next/server";
import { and, eq } from "drizzle-orm";
import { db } from "@/db";
import { intentions, intentionPreferences } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler } from "@/lib/api/withApiHandler";

export const GET = withApiHandler("Active intention", async () => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const [row] = await db.select({ selected: { id: intentions.id, title: intentions.title, details: intentions.details, archived: intentions.archived }, useNoteInReminders: intentionPreferences.useNoteInReminders })
    .from(intentionPreferences)
    .innerJoin(intentions, and(eq(intentions.id, intentionPreferences.activeIntentionId), eq(intentions.userId, intentionPreferences.userId), eq(intentions.archived, false)))
    .where(eq(intentionPreferences.userId, auth.user.userId)).limit(1);
  return NextResponse.json(row ?? { selected: null, useNoteInReminders: false }, { headers: { "Cache-Control": "no-store" } });
}, { logError: label => console.error(`${label} failed`) });
