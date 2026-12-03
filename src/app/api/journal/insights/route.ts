import { NextRequest, NextResponse } from "next/server";
import { and, eq, inArray, sql } from "drizzle-orm";
import { db } from "@/db";
import { journalInsightUsage, thoughts } from "@/db/schema";
import { requireAuth } from "@/lib/api/requireAuth";
import { withApiHandler } from "@/lib/api/withApiHandler";
import { generateJournalInsight, journalAIConfiguration } from "@/lib/journal-ai-provider";
import { JOURNAL_INSIGHT_DAILY_LIMIT, JOURNAL_INSIGHT_MAX_CHARACTERS, journalInsightRequest } from "@/lib/journal-insights";

// Leave room for the bounded 20-second provider call and database work.
export const maxDuration = 30;

const json = (body: unknown, status = 200) => NextResponse.json(body, { status, headers: { "Cache-Control": "no-store" } });
function usageWindow(now = new Date()) {
  const date = now.toISOString().slice(0, 10);
  const reset = new Date(`${date}T00:00:00.000Z`);
  reset.setUTCDate(reset.getUTCDate() + 1);
  return { date, resetAt: reset.toISOString() };
}

export const GET = withApiHandler("Journal insights status", async () => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const config = journalAIConfiguration();
  if (!config) return json({ configured: false });
  const { date, resetAt } = usageWindow();
  const [usage] = await db.select({ attempts: journalInsightUsage.attempts }).from(journalInsightUsage)
    .where(and(eq(journalInsightUsage.userId, auth.user.userId), eq(journalInsightUsage.usageDate, date)));
  return json({ configured: true, provider: config.provider, providerLabel: config.label, remaining: Math.max(0, JOURNAL_INSIGHT_DAILY_LIMIT - (usage?.attempts ?? 0)), resetAt });
}, { logError: label => console.error(`${label} failed`) });

export const POST = withApiHandler("Generate journal insight", async (request: NextRequest) => {
  const auth = await requireAuth();
  if (!auth.ok) return auth.response;
  const input = journalInsightRequest(await request.json().catch(() => null));
  if (!input) return json({ error: "Select 1–30 distinct notes and consent to sending them to the named provider" }, 400);
  const config = journalAIConfiguration();
  if (!config) return json({ error: "Journal reflections are not available right now" }, 503);
  if (input.provider !== config.provider) return json({ error: "The reflection provider changed. Refresh and review before sending notes" }, 409);
  const rows = await db.select({ id: thoughts.id, dayNumber: thoughts.dayNumber, timeInSession: thoughts.timeInSession, text: thoughts.text })
    .from(thoughts).where(and(eq(thoughts.userId, auth.user.userId), inArray(thoughts.id, input.thoughtIds)));
  if (rows.length !== input.thoughtIds.length) return json({ error: "One or more selected notes are unavailable. Refresh your journal" }, 404);
  const byId = new Map(rows.map(row => [row.id, row]));
  const notes = input.thoughtIds.map(id => byId.get(id)!);
  if (notes.some(note => !note.text.trim()) || notes.reduce((sum, note) => sum + note.text.length, 0) > JOURNAL_INSIGHT_MAX_CHARACTERS) return json({ error: "Select nonempty notes totaling at most 16,000 characters" }, 400);
  const { date, resetAt } = usageWindow();
  // Atomic per-account claim prevents concurrent requests exceeding the limit.
  // Attempts remain counted after timeouts/failures: a provider may have billed it.
  const [claim] = await db.insert(journalInsightUsage).values({ userId: auth.user.userId, usageDate: date, attempts: 1 })
    .onConflictDoUpdate({ target: [journalInsightUsage.userId, journalInsightUsage.usageDate], set: { attempts: sql`${journalInsightUsage.attempts} + 1` }, setWhere: sql`${journalInsightUsage.attempts} < ${JOURNAL_INSIGHT_DAILY_LIMIT}` })
    .returning({ attempts: journalInsightUsage.attempts });
  if (!claim) return json({ error: "Today's three reflection requests have been used. Try again after the reset", remaining: 0, resetAt }, 429);
  const insight = await generateJournalInsight(config, notes);
  const remaining = JOURNAL_INSIGHT_DAILY_LIMIT - claim.attempts;
  if (!insight) return json({ error: "Could not create a reflection. This attempt counts toward today's limit", remaining, resetAt }, 502);
  return json({ insight, provider: config.provider, thoughtIds: input.thoughtIds, remaining, resetAt });
}, { logError: label => console.error(`${label} failed`) });
