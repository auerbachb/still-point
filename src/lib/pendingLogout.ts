/**
 * #1247 — an explicit sign-out signs the user out on this device first and tells
 * the server second. With no network the server call cannot land, which would
 * leave a still-valid session cookie behind: the next successful
 * `/api/auth/me` would quietly sign the person back in. This marker records
 * that a server-side logout is still owed, so the bootstrap retries it before it
 * trusts that cookie, and a fresh sign-in drops it (a new login replaces the
 * cookie, and a late logout must not end that new session).
 *
 * `localStorage` like `cachedUser.ts`: it is read synchronously before the first
 * bootstrap request. It holds no secret, only a flag.
 */
const STORAGE_KEY = "stillpoint_pending_logout_v1";

export function hasPendingLogout(): boolean {
  if (typeof window === "undefined") return false;
  try {
    return localStorage.getItem(STORAGE_KEY) === "1";
  } catch {
    return false;
  }
}

export function markPendingLogout(): void {
  if (typeof window === "undefined") return;
  try {
    localStorage.setItem(STORAGE_KEY, "1");
  } catch {
    // Best-effort: a blocked quota only loses the retry, never the local sign-out.
  }
}

export function clearPendingLogout(): void {
  if (typeof window === "undefined") return;
  try {
    localStorage.removeItem(STORAGE_KEY);
  } catch {
    // Best-effort, as above.
  }
}

let inFlight: Promise<boolean> | null = null;

/**
 * Sends the server logout once, however many callers ask (a double tap, or the
 * bootstrap retrying while the first attempt is still pending). Resolves true
 * and clears the marker only on a 2xx; every failure resolves false and leaves
 * the marker so a later bootstrap retries.
 */
export function sendServerLogout(): Promise<boolean> {
  if (inFlight) return inFlight;
  const attempt = (async () => {
    try {
      const res = await fetch("/api/auth/logout", { method: "POST", keepalive: true });
      // A 401 means the server already holds no session for this cookie, so
      // the owed logout is effectively done; leaving the marker would trap the
      // person on the retry screen.
      if (res?.ok || res?.status === 401) {
        clearPendingLogout();
        return true;
      }
    } catch {
      // Offline or unreachable: the marker stays.
    }
    return false;
  })().finally(() => {
    inFlight = null;
  });
  inFlight = attempt;
  return attempt;
}

/**
 * Redirect sign-ins (Google, Apple) leave the page and come back through a
 * server-minted cookie, so the new session would be found by a bootstrap that
 * still sees the owed-logout marker and ended by it. Settle the owed logout
 * before leaving; resolves false (do not redirect) when it cannot be settled,
 * which only happens with no network, where the redirect could not complete.
 */
export async function settlePendingLogoutBeforeRedirect(): Promise<boolean> {
  // An in-flight logout leaves the marker set until it lands, so this joins it
  // rather than racing it: a logout that completes after a new login would
  // clear the new session's cookie.
  if (!hasPendingLogout()) return true;
  return sendServerLogout();
}
