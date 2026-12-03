import { NextRequest, NextResponse } from "next/server";
import { and, eq } from "drizzle-orm";
import { db } from "@/db";
import { habits } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler, type RouteParams } from "@/lib/api/withApiHandler";
import { habitInput } from "@/lib/habits";

export const PATCH = withApiHandler("Update habit", async (request: NextRequest, context: RouteParams<{ id: string }>) => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const { id } = await context.params;
  if (!/^[a-f\d]{8}(-[a-f\d]{4}){3}-[a-f\d]{12}$/i.test(id)) return NextResponse.json({ error: "Invalid habit" }, { status: 400 });
  const body = await request.json().catch(() => null);
  if (!body || typeof body !== "object" || Array.isArray(body)) return NextResponse.json({ error: "Invalid habit update" }, { status: 400 });
  const patch: Partial<{ name: string; color: string; archived: boolean }> = {};
  if ("name" in body || "color" in body) {
    const input = habitInput({ name: body.name ?? "unused", color: body.color });
    if (!input || ("name" in body && typeof body.name !== "string")) return NextResponse.json({ error: "Invalid name or color" }, { status: 400 });
    if ("name" in body) patch.name = input.name;
    if ("color" in body) patch.color = input.color;
  }
  if ("archived" in body) {
    if (typeof body.archived !== "boolean") return NextResponse.json({ error: "Invalid archive state" }, { status: 400 });
    patch.archived = body.archived;
  }
  if (!Object.keys(patch).length) return NextResponse.json({ error: "No habit changes supplied" }, { status: 400 });
  const [habit] = await db.update(habits).set(patch).where(and(eq(habits.id, id), eq(habits.userId, auth.user.userId))).returning();
  return habit ? NextResponse.json({ habit }) : NextResponse.json({ error: "Habit not found" }, { status: 404 });
});
