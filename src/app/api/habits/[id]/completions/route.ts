import { NextRequest, NextResponse } from "next/server";
import { and, eq } from "drizzle-orm";
import { db } from "@/db";
import { habits, habitCompletions } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler, type RouteParams } from "@/lib/api/withApiHandler";
import { isValidSessionCalendarDate } from "@/lib/sessionCalendar";

/** Explicit state, not a toggle: repeated requests cannot flip a day twice. */
export const PUT = withApiHandler("Set habit completion", async (request: NextRequest, context: RouteParams<{ id: string }>) => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const { id } = await context.params;
  const body = await request.json().catch(() => null);
  if (!/^[a-f\d]{8}(-[a-f\d]{4}){3}-[a-f\d]{12}$/i.test(id) || !body || typeof body.date !== "string" || !isValidSessionCalendarDate(body.date) || typeof body.completed !== "boolean") {
    return NextResponse.json({ error: "Supply a habit, calendar date, and completion state" }, { status: 400 });
  }
  const [habit] = await db.select({ id: habits.id }).from(habits)
    .where(and(eq(habits.id, id), eq(habits.userId, auth.user.userId), eq(habits.archived, false)));
  if (!habit) return NextResponse.json({ error: "Habit not found" }, { status: 404 });
  if (body.completed) {
    await db.insert(habitCompletions).values({ habitId: id, userId: auth.user.userId, completionDate: body.date }).onConflictDoNothing();
  } else {
    await db.delete(habitCompletions).where(and(eq(habitCompletions.habitId, id), eq(habitCompletions.userId, auth.user.userId), eq(habitCompletions.completionDate, body.date)));
  }
  return NextResponse.json({ completed: body.completed });
});
