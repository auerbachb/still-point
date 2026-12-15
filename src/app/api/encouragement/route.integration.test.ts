import { NextRequest } from "next/server";
import { afterAll, afterEach, beforeEach, expect, test, vi } from "vitest";
import { encouragementUsage, users } from "@/db/schema";
import { CONSENT_VERSION, MAX_AUDIO_BYTES } from "@/lib/encouragement";
import { getTestDb, closeTestDb, type TestDb } from "@/lib/testing/pgliteTestDb";

const getCurrentUser = vi.hoisted(() => vi.fn());
vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({ getCurrentUser }));
vi.mock("@/db", async () => ({ db: await getTestDb() }));
import { GET, POST } from "./route";

const fetchMock = vi.fn<typeof fetch>();
let db: TestDb;
let ownerId: string;
const message = "I want to settle down";
const script = "Let your shoulders soften.";
const ai = (content = script, finish_reason = "stop") =>
  Response.json({ choices: [{ finish_reason, message: { content } }] });
const mp3 = (size = 20) => new Response(new Uint8Array(size), { headers: { "Content-Type": "audio/mpeg" } });
const request = (extras: object = {}) => new NextRequest("http://test.local/api/encouragement", {
  method: "POST", headers: { "Content-Type": "application/json" },
  body: JSON.stringify({ message, consent: CONSENT_VERSION, ownerId, ...extras }),
});

beforeEach(async () => {
  db = await getTestDb();
  await db.delete(users);
  const [owner] = await db.insert(users).values({ email: "owner@test.local", username: "owner" }).returning();
  ownerId = owner.id;
  getCurrentUser.mockResolvedValue({ userId: ownerId, email: owner.email });
  vi.stubEnv("ENCOURAGEMENT_ENABLED", "true");
  vi.stubEnv("ENCOURAGEMENT_OPENAI_MODEL", "test-model");
  vi.stubEnv("ENCOURAGEMENT_OPENAI_KEY", "private-ai");
  vi.stubEnv("ENCOURAGEMENT_ELEVENLABS_KEY", "private-voice");
  vi.stubEnv("ENCOURAGEMENT_VOICE_ID", "test-voice");
  vi.stubGlobal("fetch", fetchMock.mockReset());
});
afterEach(() => { vi.unstubAllGlobals(); vi.unstubAllEnvs(); });
afterAll(closeTestDb);

test("rejects invalid input, stale account, missing consent, configuration and auth before spending", async () => {
  for (const extras of [{ message: " " }, { message: "a".repeat(241) }, { consent: true }, { consent: "" }]) {
    expect((await POST(request(extras))).status).toBe(400);
  }
  expect((await POST(request({ ownerId: "another-account" }))).status).toBe(409);
  vi.stubEnv("ENCOURAGEMENT_VOICE_ID", "../other");
  expect(await (await GET()).json()).toEqual({ configured: false, ownerId });
  expect((await POST(request())).status).toBe(503);
  getCurrentUser.mockResolvedValue(null);
  expect((await GET()).status).toBe(401);
  expect((await POST(request())).status).toBe(401);
  expect(fetchMock).not.toHaveBeenCalled();
  expect(await db.select().from(encouragementUsage)).toEqual([]);
});

test("keys alone never enable a provider call or spend a quota slot", async () => {
  for (const enabled of [undefined, "false", "1"]) {
    vi.stubEnv("ENCOURAGEMENT_ENABLED", enabled);
    expect(await (await GET()).json()).toEqual({ configured: false, ownerId });
    expect((await POST(request())).status).toBe(503);
  }
  expect(fetchMock).not.toHaveBeenCalled();
  expect(await db.select().from(encouragementUsage)).toEqual([]);
});

test("transmits only the message to OpenAI and only the spoken script to ElevenLabs", async () => {
  fetchMock.mockResolvedValueOnce(ai()).mockResolvedValueOnce(mp3());
  const result = await POST(request({ nickname: "private nickname" }));
  expect(result.status).toBe(200);
  expect(result.headers.get("Cache-Control")).toContain("no-store");
  expect(result.headers.get("X-Previews-Remaining")).toBe("2");
  expect((await result.arrayBuffer()).byteLength).toBe(20);
  const [[url, first], [voiceUrl, second]] = fetchMock.mock.calls;
  expect(url).toBe("https://api.openai.com/v1/chat/completions");
  expect(JSON.parse(String(first?.body)).messages[1].content).toBe(message);
  expect(voiceUrl).toBe("https://api.elevenlabs.io/v1/text-to-speech/test-voice?output_format=mp3_44100_128");
  expect(JSON.parse(String(second?.body))).toEqual({ text: script, model_id: "eleven_multilingual_v2" });
  for (const init of [first, second]) {
    expect(init?.body).not.toContain(ownerId);
    expect(init?.body).not.toContain("private");
    expect(init?.redirect).toBe("error");
  }
});

test("claims an atomic daily quota before provider calls, counts failures and cascades on account deletion", async () => {
  fetchMock.mockRejectedValue(new Error("private failure"));
  const results = await Promise.all(Array.from({ length: 5 }, () => POST(request())));
  expect(results.map(r => r.status).sort()).toEqual([429, 429, 502, 502, 502]);
  expect(fetchMock).toHaveBeenCalledTimes(3);
  for (const response of results) expect(await response.text()).not.toContain("private");
  expect(await (await GET()).json()).toEqual({ ownerId, configured: true, remaining: 0 });
  await db.delete(users);
  expect(await db.select().from(encouragementUsage)).toEqual([]);
});

test("rejects truncated or oversized scripts before speech and discards oversized audio", async () => {
  fetchMock.mockResolvedValueOnce(ai(script, "length")).mockResolvedValueOnce(ai("a".repeat(241)))
    .mockResolvedValueOnce(ai()).mockResolvedValueOnce(mp3(MAX_AUDIO_BYTES + 1));
  for (let i = 0; i < 3; i++) expect((await POST(request())).status).toBe(502);
  expect(fetchMock).toHaveBeenCalledTimes(4);
});
