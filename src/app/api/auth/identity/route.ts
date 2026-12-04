import { NextResponse } from "next/server";
import { eq } from "drizzle-orm";
import { db } from "@/db";
import { users } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler } from "@/lib/api/withApiHandler";

/** Read-only credential ownership proof. Unlike /me, it never evaluates or
 * applies practice-day recovery using a caller's calendar context. */
export const GET = withApiHandler("Verify credential identity", async () => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const [user] = await db.select({ userId: users.id }).from(users).where(eq(users.id, auth.user.userId)).limit(1);
  return NextResponse.json(user ?? { error: "Unauthorized" }, { status: user ? 200 : 401, headers: { "Cache-Control": "no-store" } });
}, { logError: label => console.error(`${label} failed`) });
