/** @vitest-environment jsdom */
import { act, createElement } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { clearPendingLogout, markPendingLogout } from "./pendingLogout";
import { useBuddyCalendarAuth } from "./useBuddyCalendarAuth";

(globalThis as unknown as { IS_REACT_ACT_ENVIRONMENT: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const fetchMock = vi.fn();

beforeEach(() => {
  clearPendingLogout();
  localStorage.clear();
  sessionStorage.clear();
  fetchMock.mockReset();
  vi.stubGlobal("fetch", fetchMock);
});

afterEach(() => {
  vi.unstubAllGlobals();
});

async function mount() {
  let latest: ReturnType<typeof useBuddyCalendarAuth> | null = null;
  function Probe() {
    latest = useBuddyCalendarAuth();
    return null;
  }
  const container = document.createElement("div");
  const root = createRoot(container);
  await act(async () => {
    root.render(createElement(Probe));
  });
  return { get: () => latest!, unmount: () => act(async () => root.unmount()) };
}

describe("useBuddyCalendarAuth owed logout (#1247)", () => {
  it("does not adopt the surviving cookie while a logout is still owed", async () => {
    markPendingLogout();
    fetchMock.mockRejectedValue(new TypeError("offline"));
    const view = await mount();
    expect(view.get().user).toBeNull();
    expect(view.get().authError).toBeTruthy();
    expect(fetchMock.mock.calls.some(([url]) => url === "/api/auth/me")).toBe(false);
    await view.unmount();
  });
});
