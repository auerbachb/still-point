import { NextRequest, NextResponse } from "next/server";
import { db } from "@/db";
import { atomicUpdateUsername } from "@/db/atomic";
import { users } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler } from "@/lib/api/withApiHandler";
import { isUniqueViolation } from "@/lib/dbErrors";
import { USERNAME_ERROR, isValidUsername } from "@/lib/username";
import { eq } from "drizzle-orm";

const USERNAME_TAKEN_ERROR = "Username already taken";

/**
 * The user projection returned by every PATCH response.
 *
 * This must stay COMPLETE and in step with the me / login / signup projections
 * (`src/app/api/auth/{me,login,signup}/route.ts`). The web client merges
 * responses per-field, so it tolerates an omission, but the iOS client adopts a
 * settings response *wholesale* — replacing its cached identity with exactly
 * these fields. Any user column missing here is therefore silently nulled on
 * iOS by an unrelated settings toggle: dropping the recovery trio, for
 * instance, made the recovery ramp badge vanish and today's duration jump back
 * to full until the next `me()` (issue #664).
 *
 * Adding a user-facing column? Add it here too.
 */
const RETURN_FIELDS = {
  id: users.id,
  email: users.email,
  username: users.username,
  isPublic: users.isPublic,
  currentDay: users.currentDay,
  aphorismsEnabled: users.aphorismsEnabled,
  attentionTrackingEnabled: users.attentionTrackingEnabled,
  ambientSoundEnabled: users.ambientSoundEnabled,
  dualTrackEnabled: users.dualTrackEnabled,
  secondTrackDay: users.secondTrackDay,
  focusActivityDay: users.focusActivityDay,
  longSessionPeriod: users.longSessionPeriod,
  recoveryTargetDay: users.recoveryTargetDay,
  recoveryCurrentStep: users.recoveryCurrentStep,
  recoveryTotalSteps: users.recoveryTotalSteps,
};

export const PATCH = withApiHandler(
  "Settings",
  async (request: NextRequest) => {
    const auth = await requireAuth();
    if (!auth.ok) return auth.response;

    const expected = request.headers.get("X-Expected-User-Id");
    if (expected !== null && expected !== auth.user.userId) {
      return NextResponse.json({ error: "Account changed. Reload before continuing." }, { status: 409 });
    }

    const body = await request.json();
    const updates: Record<string, unknown> = { updatedAt: new Date() };
    let hasSupportedUpdate = false;

    if (typeof body.isPublic === "boolean") {
      updates.isPublic = body.isPublic;
      hasSupportedUpdate = true;
    }

    if (typeof body.aphorismsEnabled === "boolean") {
      updates.aphorismsEnabled = body.aphorismsEnabled;
      hasSupportedUpdate = true;
    }

    if (typeof body.attentionTrackingEnabled === "boolean") {
      updates.attentionTrackingEnabled = body.attentionTrackingEnabled;
      hasSupportedUpdate = true;
    }

    if (typeof body.ambientSoundEnabled === "boolean") {
      updates.ambientSoundEnabled = body.ambientSoundEnabled;
      hasSupportedUpdate = true;
    }

    // #708: long (primary) session is morning or evening. Present-but-invalid
    // is a 400 even when another field is also being saved, so a bad value
    // never rides along on a username update.
    if (body.longSessionPeriod !== undefined) {
      if (body.longSessionPeriod !== "am" && body.longSessionPeriod !== "pm") {
        return NextResponse.json(
          { error: "longSessionPeriod must be am or pm" },
          { status: 400 },
        );
      }
      updates.longSessionPeriod = body.longSessionPeriod;
      hasSupportedUpdate = true;
    }

    if (typeof body.username === "string") {
      hasSupportedUpdate = true;
      const username = body.username.trim();
      if (!isValidUsername(username)) {
        return NextResponse.json({ error: USERNAME_ERROR }, { status: 400 });
      }

      // Case-insensitive uniqueness is enforced by `users_username_lower_unique`.
      // The NOT EXISTS guard gives a clean 409; concurrent races surface as 23505.
      const result = await atomicUpdateUsername({
        userId: auth.user.userId,
        username,
        updates,
      });

      if (!result.ok) {
        if (result.reason === "taken") {
          return NextResponse.json({ error: USERNAME_TAKEN_ERROR }, { status: 409 });
        }
        return NextResponse.json({ error: "User not found" }, { status: 404 });
      }
      return NextResponse.json({ user: result.user });
    }

    if (!hasSupportedUpdate) {
      return NextResponse.json(
        { error: "No supported settings provided" },
        { status: 400 },
      );
    }

    const [updated] = await db
      .update(users)
      .set(updates)
      .where(eq(users.id, auth.user.userId))
      .returning(RETURN_FIELDS);

    return NextResponse.json({ user: updated });
  },
  {
    mapError: (error) => {
      if (isUniqueViolation(error)) {
        return NextResponse.json({ error: USERNAME_TAKEN_ERROR }, { status: 409 });
      }
      return null;
    },
  },
);
