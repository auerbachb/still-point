import { NextRequest, NextResponse } from "next/server";
import { db } from "@/db";
import { intentionNotes } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler, type RouteParams } from "@/lib/api/withApiHandler";
import { isIntentionId } from "@/lib/intentions";
import { ownedIntention } from "@/lib/intention-store";

export const POST = withApiHandler("Save intention note", async (request: NextRequest, context: RouteParams<{ id: string }>) => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const { id } = await context.params;
  const input = await request.json().catch(() => null);
  if (!isIntentionId(id) || typeof input?.body !== "string" || !input.body.trim() || input.body.trim().length > 2000) return NextResponse.json({ error: "Use a note of 1–2,000 characters" }, { status: 400 });
  if (!await ownedIntention(auth.user.userId, id)) return NextResponse.json({ error: "Intention not found" }, { status: 404 });
  const [note] = await db.insert(intentionNotes).values({ intentionId: id, userId: auth.user.userId, body: input.body.trim() }).returning();
  return NextResponse.json({ note }, { status: 201 });
}, { logError: label => console.error(`${label} failed`) });
