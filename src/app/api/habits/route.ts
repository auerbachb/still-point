import { NextRequest, NextResponse } from "next/server";
import { and, asc, eq, gte, lte } from "drizzle-orm";
import { db } from "@/db";
import { habits, habitCompletions } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler } from "@/lib/api/withApiHandler";
import { habitDays, habitInput } from "@/lib/habits";
import { isValidSessionCalendarDate } from "@/lib/sessionCalendar";

export const GET = withApiHandler("List habits", async (request: NextRequest) => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const end = request.nextUrl.searchParams.get("end") ?? new Date().toISOString().slice(0, 10);
  if (!isValidSessionCalendarDate(end)) return NextResponse.json({ error: "Invalid calendar day" }, { status: 400 });
  const days = habitDays(end);
  const rows = await db.select().from(habits)
    .where(and(eq(habits.userId, auth.user.userId), eq(habits.archived, false)))
    .orderBy(asc(habits.createdAt), asc(habits.id));
  const completions = await db.select({ habitId: habitCompletions.habitId, completionDate: habitCompletions.completionDate })
    .from(habitCompletions)
    .where(and(eq(habitCompletions.userId, auth.user.userId), gte(habitCompletions.completionDate, days[0]), lte(habitCompletions.completionDate, end)));
  return NextResponse.json({ habits: rows, completions });
});

export const POST = withApiHandler("Create habit", async (request: NextRequest) => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const input = habitInput(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "Use a name of 1–100 characters and a six-digit hex color" }, { status: 400 });
  const [habit] = await db.insert(habits).values({ ...input, userId: auth.user.userId }).returning();
  return NextResponse.json({ habit }, { status: 201 });
});
