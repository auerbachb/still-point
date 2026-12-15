import { NextRequest, NextResponse } from "next/server";
import { and, eq, sql } from "drizzle-orm";
import { db } from "@/db";
import { encouragementUsage as usage } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler } from "@/lib/api/withApiHandler";
import { CONSENT_VERSION, MAX_MESSAGE, PREVIEWS_PER_DAY } from "@/lib/encouragement";
import { encouragementConfig, generatePreview } from "@/lib/encouragement-provider";

export const maxDuration = 35;
const headers = { "Cache-Control": "private, no-store" };
const json = (body: unknown, status = 200) => NextResponse.json(body, { status, headers });
const today = () => new Date().toISOString().slice(0, 10);
const errors = { logError: (label: string) => console.error(`${label} failed`) };

export const GET = withApiHandler("Encouragement status", async () => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const ownerId = auth.user.userId;
  if (!encouragementConfig()) return json({ configured: false, ownerId });
  const [row] = await db.select({ attempts: usage.attempts }).from(usage)
    .where(and(eq(usage.userId, ownerId), eq(usage.usageDate, today())));
  return json({ configured: true, ownerId, remaining: PREVIEWS_PER_DAY - (row?.attempts ?? 0) });
}, errors);

export const POST = withApiHandler("Encouragement preview", async (request: NextRequest) => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  if (request.headers.get("content-type")?.split(";")[0] !== "application/json") {
    return json({ error: "Expected JSON" }, 415);
  }
  const input = await request.json().catch(() => null);
  const message = typeof input?.message === "string" ? input.message.trim() : "";
  if (!message || message.length > MAX_MESSAGE || input.consent !== CONSENT_VERSION) {
    return json({ error: "Enter a short message and confirm both providers" }, 400);
  }
  const userId = auth.user.userId;
  if (input.ownerId !== userId) return json({ error: "Account changed. Reload before continuing." }, 409);
  const config = encouragementConfig();
  if (!config) return json({ error: "Voice previews are unavailable" }, 503);

  // Claim before either paid request. Timeouts can still be billed.
  const [claim] = await db.insert(usage).values({ userId, usageDate: today(), attempts: 1 })
    .onConflictDoUpdate({
      target: [usage.userId, usage.usageDate],
      set: { attempts: sql`${usage.attempts} + 1` },
      setWhere: sql`${usage.attempts} < ${PREVIEWS_PER_DAY}`,
    }).returning({ attempts: usage.attempts });
  if (!claim) return json({ error: "Try again after midnight UTC.", remaining: 0 }, 429);
  const remaining = PREVIEWS_PER_DAY - claim.attempts;
  const audio = await generatePreview(config, message);
  if (!audio) return json({ error: "Preview failed. This attempt counted toward your daily limit.", remaining }, 502);
  return new NextResponse(audio, {
    headers: { ...headers, "Content-Type": "audio/mpeg", "X-Previews-Remaining": String(remaining) },
  });
}, errors);
