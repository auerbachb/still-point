import type { Page } from "@playwright/test";

/** Records every wake lock request and explicit release on `window.__wake`.
 *  `window.__wake.systemRelease()` models the browser dropping the lock while
 *  the page stays visible: it marks the sentinel released and fires its
 *  `release` event, as the UA does (an explicit `release()` fires no event). */
export const STUB_WAKE_LOCK = `
(() => {
  window.__wake = { requests: [], releases: 0, rejectNext: false, live: [] };
  const wakeLock = {
    request(type) {
      if (window.__wake.rejectNext) {
        return Promise.reject(new DOMException("Battery saver", "NotAllowedError"));
      }
      window.__wake.requests.push(type);
      const listeners = [];
      const sentinel = {
        released: false,
        type,
        release() {
          if (!this.released) window.__wake.releases += 1;
          this.released = true;
          return Promise.resolve();
        },
        addEventListener(name, fn) { if (name === "release") listeners.push(fn); },
        removeEventListener(name, fn) {
          const i = listeners.indexOf(fn);
          if (name === "release" && i >= 0) listeners.splice(i, 1);
        },
        _fireSystemRelease() {
          this.released = true;
          listeners.slice().forEach((fn) => fn());
        },
      };
      window.__wake.live.push(sentinel);
      return Promise.resolve(sentinel);
    },
  };
  Object.defineProperty(navigator, "wakeLock", { value: wakeLock, configurable: true });
  window.__wake.systemRelease = () => {
    const held = window.__wake.live.filter((s) => !s.released);
    held.forEach((s) => s._fireSystemRelease());
    return held.length;
  };
})();
`;

type WakeState = { requests: string[]; releases: number };

export async function wakeState(page: Page): Promise<WakeState> {
  return page.evaluate(() => {
    const w = (window as unknown as { __wake: WakeState }).__wake;
    return { requests: [...w.requests], releases: w.releases };
  });
}
