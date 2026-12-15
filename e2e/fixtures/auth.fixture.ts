import { test as base, expect, type Page } from "@playwright/test";
import { calculateSessionStats, type SessionType } from "../../src/lib/constants";
import { getLocalIsoDate } from "../../src/lib/sessionCalendar";
import { DELETED_ACCOUNT_MESSAGE } from "../../src/lib/authErrors";
import { isValidUsername, USERNAME_ERROR } from "../../src/lib/username";
import { tap } from "../utils/mobile-helpers";
import { DEFAULT_INTENTION_PREFERENCES } from "../../src/lib/intentions";

type UserRecord = {
  id: string;
  email: string;
  username: string;
  isPublic: boolean;
  aphorismsEnabled: boolean;
  attentionTrackingEnabled: boolean;
  currentDay: number;
};

type SessionRecord = {
  id: string;
  dayNumber: number;
  sessionType: SessionType;
  duration: number;
  completed: boolean;
  actualTime: number;
  clearPercent: number;
  thoughtCount: number;
  breathCount?: number;
  mindStateLog: Array<{ time: number; state: string }>;
  sessionDate: string;
};

type ThoughtRecord = {
  id: string;
  sessionId: string;
  dayNumber: number;
  timeInSession: number;
  text: string;
};

type AuthedContext = {
  email: string;
  username: string;
  password: string;
};

export type MockApiState = {
  authenticated: boolean;
  /** Set of emails whose accounts have been deleted.
   * Mirrors the real `accountDeletionLog` table: emails accumulate on delete and
   * are only removed when the same email re-registers (because the backend only
   * applies the 410 guard when the user row doesn't exist — a fresh signup creates
   * a new row so subsequent logins succeed). */
  deletedEmails: Set<string>;
  user: UserRecord;
  credentials: AuthedContext;
  resetToken: string | null;
  sessions: SessionRecord[];
  thoughts: ThoughtRecord[];
  ids: { session: number; thought: number };
};

type AuthFixture = {
  ensureLoggedIn: () => Promise<AuthedContext>;
  seedHistorySessions: (count: number) => Promise<void>;
  mockApiState: MockApiState;
};

function uniqueIdentity(): AuthedContext {
  const suffix = `${Date.now()}-${Math.floor(Math.random() * 1_000_000)}`;
  return {
    email: `mobile-${suffix}@stillpoint.test`,
    username: `mobile_${suffix.replace(/[^a-z0-9]/gi, "")}`,
    password: "password123",
  };
}

function computeStats(sessions: SessionRecord[]) {
  const stats = calculateSessionStats(sessions);
  return {
    ...stats,
    bonusMinutesTotal: Math.round(stats.bonusSecondsTotal / 60),
  };
}

/** One stand-in API request, whatever carried it: `page.route` here, or the
 *  stand-in origin's HTTP server for specs whose page a service worker controls
 *  (`e2e/fixtures/stand-in-origin.ts`, #919). */
export type MockApiRequest = { method: string; pathname: string; body: unknown };
export type MockApiResponse = { status: number; body: unknown };

function json(status: number, body: unknown): MockApiResponse {
  return { status, body };
}

async function installMockApiRoutes(page: Page, state: MockApiState) {
  await page.route("**/api/**", async (route) => {
    const request = route.request();
    const { status, body } = handleMockApiRequest(state, {
      method: request.method(),
      pathname: new URL(request.url()).pathname,
      body: request.postDataJSON(),
    });
    return route.fulfill({ status, contentType: "application/json", body: JSON.stringify(body) });
  });
}

/** The stand-in API: answers one request from `state`, as the real server would. */
export function handleMockApiRequest(
  state: MockApiState,
  { method, pathname, body: requestBody }: MockApiRequest,
): MockApiResponse {
  if ((pathname === "/api/intentions" || pathname === "/api/intentions/active") && method === "GET") {
    if (!state.authenticated) return json(401, { error: "Unauthorized" });
    if (pathname.endsWith("/active")) return json(200, { selected: null, useNoteInReminders: false });
    return json(200, { intentions: [], selected: null, preferences: DEFAULT_INTENTION_PREFERENCES, hasPreferences: false, notes: [], pushEnabled: false, telegramConnected: false, telegramConfigured: false });
  }
  if (pathname === "/api/auth/me" && method === "GET") {
    if (!state.authenticated) return json(401, { error: "Unauthorized" });
    return json(200, { user: state.user });
  }

  if (pathname === "/api/auth/signup" && method === "POST") {
    const body = (requestBody ?? {}) as Partial<AuthedContext>;
    const email = String(body.email ?? "").trim().toLowerCase();
    const username = String(body.username ?? "").trim();
    const password = String(body.password ?? "");
    if (!email || !username || !password) {
      return json(400, { error: "All fields required" });
    }
    state.credentials = { email, username, password };
    state.user = {
      id: `user-${Date.now()}`,
      email,
      username,
      isPublic: false,
      aphorismsEnabled: false,
      attentionTrackingEnabled: false,
      currentDay: 1,
    };
    state.authenticated = true;
    // Mirror real backend: signing up with a previously-deleted email succeeds
    // (the signup route doesn't check accountDeletionLog) and subsequent logins
    // also succeed because the user row now exists again. Remove only this
    // specific email — other deleted emails remain locked out.
    state.deletedEmails.delete(email);
    return json(200, { user: state.user });
  }

  if (pathname === "/api/auth/login" && method === "POST") {
    const body = (requestBody ?? {}) as Partial<AuthedContext>;
    const email = String(body.email ?? "").trim().toLowerCase();
    const password = String(body.password ?? "");
    if (state.deletedEmails.has(email)) {
      return json(410, { error: DELETED_ACCOUNT_MESSAGE });
    }
    if (email !== state.credentials.email || password !== state.credentials.password) {
      return json(401, { error: "Invalid credentials" });
    }
    state.authenticated = true;
    return json(200, { user: state.user });
  }

  if (pathname === "/api/auth/logout" && method === "POST") {
    state.authenticated = false;
    return json(200, { ok: true });
  }

  if (pathname === "/api/auth/password-reset/request" && method === "POST") {
    const body = (requestBody ?? {}) as Partial<AuthedContext>;
    const email = String(body.email ?? "").trim().toLowerCase();
    if (!email || !email.includes("@")) {
      return json(400, { error: "A valid email is required" });
    }
    if (email === state.credentials.email) {
      state.resetToken = `reset-${Date.now()}`;
    }
    return json(200, {
      message: "If an account exists for that email, a reset link will arrive shortly.",
    });
  }

  if (pathname === "/api/auth/password-reset/confirm" && method === "POST") {
    const body = (requestBody ?? {}) as { token?: string; password?: string } | undefined;
    if (!body?.token || String(body?.password ?? "").length < 8) {
      return json(400, { error: "Valid token and password of at least 8 characters required" });
    }
    if (!state.resetToken || body.token !== state.resetToken) {
      return json(400, { error: "Reset link is invalid or expired" });
    }
    state.credentials = { ...state.credentials, password: String(body.password) };
    state.resetToken = null;
    return json(200, { ok: true });
  }

  if (pathname === "/api/settings" && method === "PATCH") {
    if (!state.authenticated) return json(401, { error: "Unauthorized" });
    const body = (requestBody ?? {}) as {
      username?: string;
      isPublic?: boolean;
      aphorismsEnabled?: boolean;
      attentionTrackingEnabled?: boolean;
    };

    let hasSupportedUpdate = false;

    if (body.username !== undefined) {
      hasSupportedUpdate = true;
      const username = String(body.username).trim();
      if (!isValidUsername(username)) {
        return json(400, { error: USERNAME_ERROR });
      }
      if (username.toLowerCase() === "taken_name") {
        return json(409, { error: "Username already taken" });
      }
      state.user.username = username;
      state.credentials.username = username;
    }
    if (typeof body.isPublic === "boolean") {
      hasSupportedUpdate = true;
      state.user.isPublic = body.isPublic;
    }
    if (typeof body.aphorismsEnabled === "boolean") {
      hasSupportedUpdate = true;
      state.user.aphorismsEnabled = body.aphorismsEnabled;
    }
    if (typeof body.attentionTrackingEnabled === "boolean") {
      hasSupportedUpdate = true;
      state.user.attentionTrackingEnabled = body.attentionTrackingEnabled;
    }
    if (!hasSupportedUpdate) {
      return json(400, { error: "No supported settings provided" });
    }
    return json(200, { user: state.user });
  }

  if (pathname === "/api/sessions" && method === "GET") {
    if (!state.authenticated) return json(401, { error: "Unauthorized" });
    const sessions = [...state.sessions].sort((a, b) => b.dayNumber - a.dayNumber);
    return json(200, { sessions, stats: computeStats(sessions) });
  }

  if (pathname === "/api/sessions" && method === "POST") {
    if (!state.authenticated) return json(401, { error: "Unauthorized" });
    const body = (requestBody ?? {}) as Partial<SessionRecord>;
    const session: SessionRecord = {
      id: `session-${state.ids.session++}`,
      dayNumber: Number(body.dayNumber ?? state.user.currentDay),
      sessionType:
        body.sessionType === "quick" || body.sessionType === "breath"
          ? body.sessionType
          : "standard",
      duration: Number(body.duration ?? 60),
      completed: Boolean(body.completed ?? true),
      actualTime: Number(body.actualTime ?? body.duration ?? 60),
      clearPercent: Number(body.clearPercent ?? 100),
      thoughtCount: Number(body.thoughtCount ?? 0),
      breathCount: typeof body.breathCount === "number" ? body.breathCount : undefined,
      mindStateLog: Array.isArray(body.mindStateLog) ? body.mindStateLog : [],
      sessionDate: String(body.sessionDate ?? getLocalIsoDate()),
    };
    state.sessions.push(session);
    if (session.completed && session.sessionType === "standard") state.user.currentDay += 1;
    return json(200, { session });
  }

  if (pathname === "/api/board" && method === "GET") {
    if (!state.authenticated) return json(401, { error: "Unauthorized" });
    const board = [
      { username: "contemplative_practitioner", currentDay: 128, streak: 42, avgClear: 91 },
      { username: state.user.username, currentDay: state.user.currentDay, streak: 9, avgClear: 84 },
      { username: "quiet_mind", currentDay: 64, streak: 7, avgClear: 77 },
      { username: "stillness_seeker_2026", currentDay: 31, streak: 3, avgClear: 68 },
    ];
    return json(200, { board });
  }

  if (pathname === "/api/encouragement" && method === "GET") return json(200, { configured: false, ownerId: state.user.id });

  if (pathname === "/api/journal/insights" && method === "GET") return json(200, { configured: false });

  if (pathname === "/api/thoughts" && method === "GET") {
    if (!state.authenticated) return json(401, { error: "Unauthorized" });
    const thoughts = [...state.thoughts].sort((a, b) => {
      if (a.dayNumber !== b.dayNumber) {
        return b.dayNumber - a.dayNumber;
      }
      return a.timeInSession - b.timeInSession;
    });
    return json(200, { thoughts });
  }

  if (pathname === "/api/account" && method === "DELETE") {
    if (!state.authenticated) return json(401, { error: "Unauthorized" });
    // Model deletion: clear all account data and add this email to the deleted set.
    // Other emails already in the set remain unaffected.
    state.deletedEmails.add(state.credentials.email);
    state.authenticated = false;
    state.sessions = [];
    state.thoughts = [];
    state.resetToken = null;
    return json(200, { ok: true });
  }

  if (pathname === "/api/thoughts/batch" && method === "POST") {
    if (!state.authenticated) return json(401, { error: "Unauthorized" });
    const body = requestBody as
      | { sessionId?: string; dayNumber?: number; thoughts?: Array<{ timeInSession: number; text: string }> }
      | undefined;
    const sessionId = body?.sessionId ?? `session-${Math.max(state.ids.session - 1, 1)}`;
    const dayNumber = Number(body?.dayNumber ?? state.user.currentDay);
    const created = (body?.thoughts ?? []).map((thought) => ({
      id: `thought-${state.ids.thought++}`,
      sessionId,
      dayNumber,
      timeInSession: Number(thought.timeInSession),
      text: thought.text,
    }));
    state.thoughts.push(...created);
    return json(200, { thoughts: created });
  }

  return json(404, { error: `No mock for ${method} ${pathname}` });
}

export const test = base.extend<AuthFixture>({
  mockApiState: async ({ page }, use) => {
    const credentials = uniqueIdentity();
    const state: MockApiState = {
      authenticated: false,
      deletedEmails: new Set<string>(),
      credentials,
      user: {
        id: `user-${Date.now()}`,
        email: credentials.email,
        username: credentials.username,
        isPublic: false,
        aphorismsEnabled: false,
        attentionTrackingEnabled: false,
        currentDay: 1,
      },
      resetToken: null,
      sessions: [],
      thoughts: [],
      ids: { session: 1, thought: 1 },
    };

    await installMockApiRoutes(page, state);
    await use(state);
  },

  ensureLoggedIn: async ({ page, mockApiState }, use) => {
    await use(async () => {
      // Signed-in Home's start button. `exact: true` is required: a substring match
      // on "Begin" also finds the sign-up form's "Begin the journey" submit, which
      // stays on screen when sign-up fails, so the check would pass without a
      // sign-in and the spec would fail at some later step instead (#906).
      const homeBeginButton = page.getByRole("button", { name: "Begin", exact: true });

      if (mockApiState.authenticated) {
        await page.goto("/app");
        await expect(
          homeBeginButton,
          "ensureLoggedIn: already signed in, but /app did not show signed-in Home",
        ).toBeVisible();
        return mockApiState.credentials;
      }

      await page.goto("/app");
      await tap(page.getByRole("button", { name: "sign up" }));
      await page.getByPlaceholder("email").fill(mockApiState.credentials.email);
      await page.getByPlaceholder("username").fill(mockApiState.credentials.username);
      await page.getByPlaceholder("password").fill(mockApiState.credentials.password);
      await tap(page.getByRole("button", { name: "Begin the journey" }));
      await expect(homeBeginButton, "ensureLoggedIn: sign-up did not reach signed-in Home").toBeVisible();
      return mockApiState.credentials;
    });
  },

  seedHistorySessions: async ({ mockApiState }, use) => {
    await use(async (count: number) => {
      mockApiState.sessions = [];
      mockApiState.thoughts = [];
      mockApiState.ids = { session: 1, thought: 1 };
      for (let day = 1; day <= count; day += 1) {
        const session: SessionRecord = {
          id: `session-${mockApiState.ids.session++}`,
          dayNumber: day,
          sessionType: "standard",
          duration: 60 + (day - 1) * 10,
          completed: true,
          actualTime: 60 + (day - 1) * 10,
          clearPercent: Math.max(55, 90 - (day % 9) * 3),
          thoughtCount: day % 3,
          mindStateLog: [],
          sessionDate: getLocalIsoDate(-(count - day)),
        };
        mockApiState.sessions.push(session);
        for (let i = 0; i < session.thoughtCount; i += 1) {
          mockApiState.thoughts.push({
            id: `thought-${mockApiState.ids.thought++}`,
            sessionId: session.id,
            dayNumber: session.dayNumber,
            timeInSession: 10 * (i + 1),
            text: `seed thought ${day}-${i + 1}`,
          });
        }
      }
      mockApiState.user.currentDay = count + 1;
    });
  },
});

export { expect };
