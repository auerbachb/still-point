import { NextRequest, NextResponse } from "next/server";
import { and, eq } from "drizzle-orm";
import { db } from "@/db";
import { intentions, intentionPreferences } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler, type RouteParams } from "@/lib/api/withApiHandler";
import { isIntentionId } from "@/lib/intentions";

export const PATCH = withApiHandler("Update intention", async (request: NextRequest, context: RouteParams<{ id: string }>) => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const { id } = await context.params;
  const body = await request.json().catch(() => null);
  if (!isIntentionId(id) || !body || typeof body !== "object" || Array.isArray(body)) return NextResponse.json({ error: "Invalid intention update" }, { status: 400 });
  const patch: Partial<{ title: string; details: string; archived: boolean }> = {};
  if ("title" in body) {
    if (typeof body.title !== "string" || !body.title.trim() || body.title.trim().length > 80) return NextResponse.json({ error: "Use a title of 1–80 characters" }, { status: 400 });
    patch.title = body.title.trim();
  }
  if ("details" in body) {
    if (typeof body.details !== "string" || body.details.trim().length > 2000) return NextResponse.json({ error: "Use details up to 2,000 characters" }, { status: 400 });
    patch.details = body.details.trim();
  }
  if ("archived" in body) {
    if (typeof body.archived !== "boolean") return NextResponse.json({ error: "Invalid archive state" }, { status: 400 });
    patch.archived = body.archived;
  }
  if (!Object.keys(patch).length) return NextResponse.json({ error: "No changes supplied" }, { status: 400 });
  const [intention] = await db.update(intentions).set(patch).where(and(eq(intentions.id, id), eq(intentions.userId, auth.user.userId))).returning();
  if (!intention) return NextResponse.json({ error: "Intention not found" }, { status: 404 });
  if (patch.archived) {
    await db.update(intentionPreferences).set({ activeIntentionId: null, remindersEnabled: false })
      .where(and(eq(intentionPreferences.userId, auth.user.userId), eq(intentionPreferences.activeIntentionId, id)));
  }
  return NextResponse.json({ intention });
}, { logError: label => console.error(`${label} failed`) });
