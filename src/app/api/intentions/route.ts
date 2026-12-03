import { NextRequest, NextResponse } from "next/server";
import { db } from "@/db";
import { intentions } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler } from "@/lib/api/withApiHandler";
import { intentionInput } from "@/lib/intentions";
import { loadIntentionState } from "@/lib/intention-store";

export const GET = withApiHandler("List intentions", async () => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  return NextResponse.json(await loadIntentionState(auth.user.userId), { headers: { "Cache-Control": "no-store" } });
}, { logError: label => console.error(`${label} failed`) });

export const POST = withApiHandler("Create intention", async (request: NextRequest) => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const input = intentionInput(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "Use a title of 1–80 characters and details up to 2,000 characters" }, { status: 400 });
  const [intention] = await db.insert(intentions).values({ ...input, userId: auth.user.userId }).returning();
  return NextResponse.json({ intention }, { status: 201 });
}, { logError: label => console.error(`${label} failed`) });
