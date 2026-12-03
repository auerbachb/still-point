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
      if (res?.ok) {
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
