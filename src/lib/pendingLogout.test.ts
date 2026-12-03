// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import {
  clearPendingLogout,
  hasPendingLogout,
  markPendingLogout,
  sendServerLogout,
  settlePendingLogoutBeforeRedirect,
} from "@/lib/pendingLogout";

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

describe("pendingLogout (#1247)", () => {
  test("a 401 on the owed logout counts as done", async () => {
    markPendingLogout();
    fetchMock.mockResolvedValueOnce({ ok: false, status: 401 });
    await expect(sendServerLogout()).resolves.toBe(true);
    expect(hasPendingLogout()).toBe(false);
  });

  test("a 500 keeps the marker", async () => {
    markPendingLogout();
    fetchMock.mockResolvedValueOnce({ ok: false, status: 500 });
    await expect(sendServerLogout()).resolves.toBe(false);
    expect(hasPendingLogout()).toBe(true);
  });

  test("redirect sign-in settles the owed logout first, or holds when offline", async () => {
    await expect(settlePendingLogoutBeforeRedirect()).resolves.toBe(true);
    expect(fetchMock).not.toHaveBeenCalled();

    markPendingLogout();
    fetchMock.mockRejectedValueOnce(new TypeError("offline"));
    await expect(settlePendingLogoutBeforeRedirect()).resolves.toBe(false);
    expect(hasPendingLogout()).toBe(true);

    fetchMock.mockResolvedValueOnce({ ok: true, status: 200 });
    await expect(settlePendingLogoutBeforeRedirect()).resolves.toBe(true);
    expect(hasPendingLogout()).toBe(false);
  });

  test("a sign-in waits for a logout already in flight instead of racing it", async () => {
    markPendingLogout();
    let release!: (r: unknown) => void;
    fetchMock.mockReturnValueOnce(new Promise((resolve) => (release = resolve)));
    void sendServerLogout();
    let settled = false;
    const gate = settlePendingLogoutBeforeRedirect().then(() => {
      settled = true;
    });
    await Promise.resolve();
    expect(settled).toBe(false);
    release({ ok: true, status: 200 });
    await gate;
    expect(settled).toBe(true);
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  test("the owed logout is still remembered when localStorage writes fail", () => {
    const spy = vi.spyOn(Storage.prototype, "setItem").mockImplementationOnce(() => {
      throw new DOMException("quota", "QuotaExceededError");
    });
    markPendingLogout();
    expect(hasPendingLogout()).toBe(true);
    expect(sessionStorage.getItem("stillpoint_pending_logout_v1")).toBe("1");
    spy.mockRestore();
  });

  test("a logout whose marker another tab already cleared is not sent", async () => {
    markPendingLogout();
    localStorage.removeItem("stillpoint_pending_logout_v1");
    sessionStorage.removeItem("stillpoint_pending_logout_v1");
    await expect(sendServerLogout()).resolves.toBe(true);
    expect(fetchMock).not.toHaveBeenCalled();
  });
});
