import "server-only";
import { JOURNAL_AI_LABELS, JOURNAL_INSIGHT_INSTRUCTIONS, journalInsightInput, parseJournalInsight, type JournalAIProvider, type JournalInsight, type JournalSourceNote } from "./journal-insights";

export type JournalAIConfiguration = { provider: JournalAIProvider; label: string; model: string; apiKey: string };

export function journalAIConfiguration(): JournalAIConfiguration | null {
  const provider = process.env.JOURNAL_AI_PROVIDER;
  const model = process.env.JOURNAL_AI_MODEL?.trim();
  const apiKey = process.env.JOURNAL_AI_API_KEY?.trim();
  if ((provider !== "gemini" && provider !== "openai") || !model || !/^[a-z\d][a-z\d._-]{0,99}$/i.test(model) || !apiKey) return null;
  return { provider, label: JOURNAL_AI_LABELS[provider], model, apiKey };
}

/** Fixed provider hosts, header-only credentials, no provider/body logging. */
export async function generateJournalInsight(config: JournalAIConfiguration, notes: JournalSourceNote[]): Promise<JournalInsight | null> {
  const input = journalInsightInput(notes);
  try {
    const gemini = config.provider === "gemini";
    const response = await fetch(gemini
      ? `https://generativelanguage.googleapis.com/v1beta/models/${config.model}:generateContent`
      : "https://api.openai.com/v1/chat/completions", {
      method: "POST",
      headers: { "Content-Type": "application/json", ...(gemini ? { "x-goog-api-key": config.apiKey } : { Authorization: `Bearer ${config.apiKey}` }) },
      body: JSON.stringify(gemini ? {
        systemInstruction: { parts: [{ text: JOURNAL_INSIGHT_INSTRUCTIONS }] },
        contents: [{ role: "user", parts: [{ text: input }] }],
        generationConfig: { responseMimeType: "application/json", maxOutputTokens: 1200, temperature: 0.3 },
      } : {
        model: config.model,
        messages: [{ role: "system", content: JOURNAL_INSIGHT_INSTRUCTIONS }, { role: "user", content: input }],
        response_format: { type: "json_object" }, max_completion_tokens: 1200, store: false,
      }),
      signal: AbortSignal.timeout(20_000),
    });
    if (!response.ok) return null;
    const raw = await response.text();
    if (raw.length > 50_000) return null;
    const data = JSON.parse(raw);
    const candidate = gemini ? data.candidates?.[0] : data.choices?.[0];
    // Do not display partial/truncated or provider-blocked output.
    if (gemini ? candidate?.finishReason !== "STOP" : candidate?.finish_reason !== "stop") return null;
    const text = gemini ? candidate.content?.parts?.filter((part: { thought?: boolean }) => !part.thought).map((part: { text?: string }) => part.text ?? "").join("") : candidate.message?.content;
    if (typeof text !== "string" || text.length > 12_000) return null;
    return parseJournalInsight(JSON.parse(text), notes.length);
  } catch {
    // Errors can contain provider URLs, credentials or journal content.
    return null;
  }
}
