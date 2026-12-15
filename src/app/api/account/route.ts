import { NextRequest, NextResponse } from "next/server";
import { deleteUserAccount } from "@/lib/accountDeletion";
import { clearAuthCookie } from "@/lib/auth";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler } from "@/lib/api/withApiHandler";

/**
 * `DELETE /api/account` — permanently delete the authenticated user's account.
 * JWT-only session: clearing the auth cookie invalidates the client (same as logout).
 */
export const DELETE = withApiHandler("Account deletion", async (request: NextRequest) => {
  const clearCookieBestEffort = async () => {
    try {
      await clearAuthCookie();
    } catch (cookieError) {
      console.error("Account deletion cookie clear failed:", cookieError);
    }
  };

  const auth = await requireAuth();
  if (!auth.ok) return auth.response;

  // Web tabs share a cookie, but can still show different signed-in users.
  // Existing native clients do not send an expected account.
  const expected = request.headers.get("X-Expected-User-Id");
  if (expected !== null && expected !== auth.user.userId) {
    return NextResponse.json({ error: "Account changed. Reload before continuing." }, { status: 409 });
  }

  const deleted = await deleteUserAccount(auth.user.userId);

  if (!deleted) {
    await clearCookieBestEffort();
    return NextResponse.json({ error: "Account not found" }, { status: 404 });
  }

  await clearCookieBestEffort();
  return NextResponse.json({ ok: true });
});
