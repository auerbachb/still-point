import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
vi.mock("server-only", () => ({}));
import { generateJournalInsight, journalAIConfiguration, type JournalAIConfiguration } from "./journal-ai-provider";
const note = { id: "private-note-id", dayNumber: 2, timeInSession: 10, text: "My private planning note" };
const output = { summary: "Planning appears in this selection.", themes: [{ title: "Planning", observation: "Plans may be present.", noteRefs: [1] }], reflectionQuestion: "What do you notice?" };
const fetchMock = vi.fn<typeof fetch>();
const config = (provider: "gemini" | "openai"): JournalAIConfiguration => ({ provider, model: "test-model", apiKey: "private-provider-key", label: provider });
const body = (provider: "gemini" | "openai", text = JSON.stringify(output), reason = provider === "gemini" ? "STOP" : "stop") => provider === "gemini" ? { candidates: [{ finishReason: reason, content: { parts: [{ text }] } }] } : { choices: [{ finish_reason: reason, message: { content: text } }] };

beforeEach(() => { vi.stubGlobal("fetch", fetchMock); fetchMock.mockReset(); });
afterEach(() => { vi.unstubAllGlobals(); vi.unstubAllEnvs(); });

describe("explicit server configuration", () => {
  test("requires a supported provider, explicit model and dedicated key", () => {
    vi.stubEnv("JOURNAL_AI_PROVIDER", "gemini"); vi.stubEnv("JOURNAL_AI_MODEL", "test-model"); vi.stubEnv("JOURNAL_AI_API_KEY", "private-provider-key");
    expect(journalAIConfiguration()?.label).toBe("Google Gemini");
    vi.stubEnv("JOURNAL_AI_MODEL", "../../redirect"); expect(journalAIConfiguration()).toBeNull();
    vi.stubEnv("JOURNAL_AI_MODEL", "test-model"); vi.stubEnv("JOURNAL_AI_API_KEY", ""); expect(journalAIConfiguration()).toBeNull();
    vi.stubEnv("JOURNAL_AI_PROVIDER", "unknown"); expect(journalAIConfiguration()).toBeNull();
  });
});

for (const provider of ["gemini", "openai"] as const) describe(`${provider} adapter`, () => {
  test("uses fixed HTTPS host, header credentials and private-content minimization", async () => {
    fetchMock.mockResolvedValue(new Response(JSON.stringify(body(provider))));
    expect(await generateJournalInsight(config(provider), [note])).toEqual(output);
    const [url, init] = fetchMock.mock.calls[0];
    expect(String(url)).toBe(provider === "gemini" ? "https://generativelanguage.googleapis.com/v1beta/models/test-model:generateContent" : "https://api.openai.com/v1/chat/completions");
    expect(String(url)).not.toContain(config(provider).apiKey);
    const headers = new Headers(init?.headers);
    expect(headers.get(provider === "gemini" ? "x-goog-api-key" : "Authorization")).toBe(provider === "gemini" ? config(provider).apiKey : `Bearer ${config(provider).apiKey}`);
    expect(init?.body).not.toContain(note.id);
    expect(init?.body).toContain(note.text);
    const payload = JSON.parse(String(init?.body));
    if (provider === "openai") expect(payload.store).toBe(false);
  });
  test("rejects truncated, blocked and invalid citations", async () => {
    for (const response of [body(provider, JSON.stringify(output), "length"), body(provider, "not-json"), body(provider, JSON.stringify({ ...output, themes: [{ ...output.themes[0], noteRefs: [2] }] }))]) {
      fetchMock.mockResolvedValue(new Response(JSON.stringify(response)));
      expect(await generateJournalInsight(config(provider), [note])).toBeNull();
    }
  });
  test("fails without logging credentials or private response bodies", async () => {
    const log = vi.spyOn(console, "error").mockImplementation(() => {});
    fetchMock.mockRejectedValue(new Error(`private-provider-key ${note.text}`));
    expect(await generateJournalInsight(config(provider), [note])).toBeNull();
    fetchMock.mockResolvedValue(new Response("private body", { status: 429 }));
    expect(await generateJournalInsight(config(provider), [note])).toBeNull();
    expect(log).not.toHaveBeenCalled(); log.mockRestore();
  });
});
