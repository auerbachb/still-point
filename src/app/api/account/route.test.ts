import { NextRequest } from "next/server";
import { beforeEach, expect, test, vi } from "vitest";
import { DELETE } from "./route";

const { clearAuthCookie, deleteUserAccount } = vi.hoisted(() => ({
  clearAuthCookie: vi.fn(),
  deleteUserAccount: vi.fn().mockResolvedValue(true),
}));
vi.mock("@/lib/auth", () => ({
  getCurrentUser: async () => ({ userId: "current", email: "current@example.test" }),
  clearAuthCookie,
}));
vi.mock("@/lib/accountDeletion", () => ({ deleteUserAccount }));

const deletion = (ownerId?: string) => DELETE(new NextRequest("http://test.local/api/account", {
  method: "DELETE",
  headers: ownerId ? { "X-Expected-User-Id": ownerId } : {},
}));

beforeEach(() => vi.clearAllMocks());

test("a stale tab cannot delete another account or clear its session", async () => {
  expect((await deletion("previous")).status).toBe(409);
  expect(deleteUserAccount).not.toHaveBeenCalled();
  expect(clearAuthCookie).not.toHaveBeenCalled();
});

test.each(["current", undefined])("accepts the current or legacy client identity (%s)", async ownerId => {
  expect((await deletion(ownerId)).status).toBe(200);
  expect(deleteUserAccount).toHaveBeenCalledWith("current");
  expect(clearAuthCookie).toHaveBeenCalledOnce();
});
