import { mkdirSync } from "node:fs";
import path from "node:path";
import type { Page } from "@playwright/test";
import { test, expect } from "../fixtures/auth.fixture";
import { tap, tapWithControlReveal } from "../utils/mobile-helpers";

// #1195 / #1207: the light-mode audit. Screens render with the light palette (#29)
// at a phone and a desktop width. #1207 adds the focus picker and timer, breath
// counting, the buddy hub and an active buddy session, focus games, the
// delete-account confirm step, and the offline strip; a clicked Light toggle
// that survives reload; and a contrast check of --overlay-text on the light
// green and amber fills. Set LIGHT_AUDIT_DIR to keep screenshots outside test-results.

// Runs once, on the narrow Chromium project. The three projects in
// playwright.config.ts would otherwise repeat the same two-width pass.
test.beforeEach(({}, testInfo) => {
  test.skip(testInfo.project.name !== "mobile-chromium-narrow", "light-mode audit runs once");
});

const WIDTHS = {
  phone: { width: 390, height: 844 },
  desktop: { width: 1280, height: 800 },
} as const;

const OUT_DIR = process.env.LIGHT_AUDIT_DIR ?? path.join("test-results", "light-mode-audit");

/** Force the explicit light choice (the Settings toggle writes this key, #29). */
async function forceLight(page: Page) {
  await page.addInitScript(() => {
    try {
      window.localStorage.setItem("stillpoint_theme", "light");
    } catch {
      /* storage blocked: the page still renders its default theme */
    }
  });
}

/** The page is on the light palette: the explicit attribute is set and the body
 *  background resolves to a light colour (luminance above 0.8). */
async function expectLightSurface(page: Page) {
  await expect
    .poll(() => page.evaluate(() => document.documentElement.getAttribute("data-theme")))
    .toBe("light");
  const luminance = await page.evaluate(() => {
    const m = getComputedStyle(document.body).backgroundColor.match(/\d+(\.\d+)?/g)!.map(Number);
    const lin = (c: number) => {
      const s = c / 255;
      return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
    };
    return 0.2126 * lin(m[0]) + 0.7152 * lin(m[1]) + 0.0722 * lin(m[2]);
  });
  expect(luminance, "body background is light").toBeGreaterThan(0.8);
  await expectReadableControls(page);
}

/** Field fills and control text, composited the way the browser paints them.
 *  The body check above passes even when an input turns dark grey on cream
 *  (the --overlay-bg bug), so this asserts what actually breaks: every visible
 *  field sits on a light fill, and every enabled control's text reaches 4.5:1
 *  against the fill it is painted on. Disabled controls are exempt (dimmed). */
async function expectReadableControls(page: Page) {
  const problems = await page.evaluate(() => {
    type Rgba = { r: number; g: number; b: number; a: number };
    const parse = (s: string): Rgba => {
      const m = s.match(/[\d.]+/g)!.map(Number);
      return { r: m[0], g: m[1], b: m[2], a: m.length > 3 ? m[3] : 1 };
    };
    const over = (f: Rgba, b: Rgba): Rgba => ({
      r: f.r * f.a + b.r * (1 - f.a),
      g: f.g * f.a + b.g * (1 - f.a),
      b: f.b * f.a + b.b * (1 - f.a),
      a: 1,
    });
    const lum = ({ r, g, b }: Rgba) => {
      const lin = (c: number) => {
        const s = c / 255;
        return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
      };
      return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
    };
    const ratio = (a: Rgba, b: Rgba) => {
      const [hi, lo] = [lum(a), lum(b)].sort((x, y) => y - x);
      return (hi + 0.05) / (lo + 0.05);
    };
    // Effective paint behind an element: composite translucent ancestor
    // backgrounds down to the first opaque one, over white if none is opaque.
    const paintUnder = (el: Element): Rgba => {
      const layers: Rgba[] = [];
      for (let cur: Element | null = el; cur; cur = cur.parentElement) {
        const c = parse(getComputedStyle(cur).backgroundColor);
        if (c.a > 0) layers.push(c);
        if (c.a >= 1) break;
      }
      let base: Rgba = { r: 255, g: 255, b: 255, a: 1 };
      for (let i = layers.length - 1; i >= 0; i--) base = over(layers[i], base);
      return base;
    };
    const visible = (el: Element) => {
      const r = el.getBoundingClientRect();
      const cs = getComputedStyle(el);
      return r.width > 0 && r.height > 0 && cs.visibility !== "hidden" && cs.display !== "none";
    };
    const gradientStops = (el: Element): Rgba[] => {
      const img = getComputedStyle(el).backgroundImage;
      if (!img || img === "none") return [];
      const stops: Rgba[] = [];
      for (const match of img.matchAll(/rgba?\(([^)]+)\)/g)) {
        const parts = match[1].split(",").map((part) => Number(part.trim()));
        if (parts.length >= 3 && parts.every((part) => Number.isFinite(part))) {
          stops.push({ r: parts[0], g: parts[1], b: parts[2], a: parts.length > 3 ? parts[3] : 1 });
        }
      }
      return stops;
    };
    const out: string[] = [];
    const controls = [...document.querySelectorAll("input, textarea, select, button, a[href]")].filter(visible);
    for (const el of controls) {
      const h = el as HTMLButtonElement;
      if (h.disabled) continue;
      const label = (el.getAttribute("aria-label") || el.textContent || el.getAttribute("placeholder") || el.tagName)
        .trim().replace(/\s+/g, " ").slice(0, 40);
      const bg = paintUnder(el);
      const isField = el.tagName === "INPUT" || el.tagName === "TEXTAREA" || el.tagName === "SELECT";
      if (isField && lum(bg) < 0.7) out.push(`field fill is dark (${lum(bg).toFixed(2)}): ${label}`);
      // Empty controls (the focus-game squares) have no glyphs to read.
      if (!isField && !(el.textContent || "").trim()) continue;
      // A gradient is the paint; background-color on that element is transparent,
      // which would score the label against the page instead of the fill.
      const stops = gradientStops(el);
      const surfaces = stops.length
        ? stops.map((stop) => {
            const parent = paintUnder(el.parentElement ?? el);
            const opacity = Number(getComputedStyle(el).opacity) || 1;
            return over({ ...stop, a: stop.a * opacity }, parent);
          })
        : [bg];
      const fgColor = parse(getComputedStyle(el).color);
      const worst = Math.min(...surfaces.map((surface) => ratio(over(fgColor, surface), surface)));
      if (worst < 4.5) out.push(`control text ${worst.toFixed(2)}:1 on fill: ${label}`);
    }
    const texts = [...document.querySelectorAll("h1, h2, h3, p, label, [role='status']")].filter(visible);
    for (const el of texts) {
      if (!el.textContent?.trim()) continue;
      const bg = paintUnder(el);
      const fg = over(parse(getComputedStyle(el).color), bg);
      const r = ratio(fg, bg);
      if (r < 4.5) {
        const label = el.textContent.trim().replace(/\s+/g, " ").slice(0, 40);
        out.push(`text ${r.toFixed(2)}:1 on paint: ${label}`);
      }
    }
    return out;
  });
  expect(problems, "readable controls on light fills").toEqual([]);
}

/**
 * #1207: `--overlay-text` on the light green and amber fills.
 * BlockTimer paints that token on a filled (green) block and `--block-label-current`
 * on the current (amber) block. History's journey bars have no glyphs on the
 * fills, so those segments are scored with the resolved `--overlay-text` token.
 */
async function expectOverlayTextOnFills(page: Page, kind: "blocks" | "history") {
  const problems = await page.evaluate((which) => {
    type Rgba = { r: number; g: number; b: number; a: number };
    const parse = (s: string): Rgba | null => {
      const m = s.match(/[\d.]+/g);
      if (!m || m.length < 3) return null;
      const n = m.map(Number);
      return { r: n[0], g: n[1], b: n[2], a: n.length > 3 ? n[3] : 1 };
    };
    const over = (f: Rgba, b: Rgba): Rgba => ({
      r: f.r * f.a + b.r * (1 - f.a),
      g: f.g * f.a + b.g * (1 - f.a),
      b: f.b * f.a + b.b * (1 - f.a),
      a: 1,
    });
    const lum = ({ r, g, b }: Rgba) => {
      const lin = (c: number) => {
        const s = c / 255;
        return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
      };
      return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
    };
    const ratio = (a: Rgba, b: Rgba) => {
      const [hi, lo] = [lum(a), lum(b)].sort((x, y) => y - x);
      return (hi + 0.05) / (lo + 0.05);
    };
    const paintUnder = (el: Element | null): Rgba => {
      const layers: Rgba[] = [];
      for (let cur: Element | null = el; cur; cur = cur.parentElement) {
        const c = parse(getComputedStyle(cur).backgroundColor);
        if (c && c.a > 0) layers.push(c);
        if (c && c.a >= 1) break;
      }
      let base: Rgba = { r: 255, g: 255, b: 255, a: 1 };
      for (let i = layers.length - 1; i >= 0; i--) base = over(layers[i], base);
      return base;
    };
    const fromHex = (hex: string): Rgba | null => {
      const digits = hex.slice(1);
      const full = digits.length === 3 ? [...digits].map((digit) => digit + digit).join("") : digits;
      if (!/^[0-9a-fA-F]{6}$/.test(full)) return null;
      return {
        r: Number.parseInt(full.slice(0, 2), 16),
        g: Number.parseInt(full.slice(2, 4), 16),
        b: Number.parseInt(full.slice(4, 6), 16),
        a: 1,
      };
    };
    const stopsOf = (el: Element): Rgba[] => {
      const img = getComputedStyle(el).backgroundImage;
      const stops: Rgba[] = [];
      for (const match of img.matchAll(/rgba?\(([^)]+)\)|#[0-9a-fA-F]{3,8}/g)) {
        if (match[1]) {
          const parts = match[1].split(/[,\s/]+/).map((part) => part.trim()).filter((part) => part !== "");
          const nums = parts.map(Number).filter((part) => Number.isFinite(part));
          if (nums.length >= 3) {
            stops.push({ r: nums[0], g: nums[1], b: nums[2], a: nums.length > 3 ? nums[3] : 1 });
          }
        } else {
          const hex = fromHex(match[0]);
          if (hex) stops.push(hex);
        }
      }
      return stops;
    };
    const mix = (a: Rgba, b: Rgba, t: number): Rgba => ({
      r: a.r + (b.r - a.r) * t,
      g: a.g + (b.g - a.g) * t,
      b: a.b + (b.b - a.b) * t,
      a: a.a + (b.a - a.a) * t,
    });
    // `to top`: first stop at the bottom. `to right` / default: first stop at the left.
    const stopAt = (el: Element, x: number, y: number): Rgba | null => {
      const stops = stopsOf(el);
      if (stops.length === 0) return null;
      const rect = el.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) return null;
      const img = getComputedStyle(el).backgroundImage;
      let t = (x - rect.left) / rect.width;
      if (img.includes("to top")) t = (rect.bottom - y) / rect.height;
      else if (img.includes("to bottom")) t = (y - rect.top) / rect.height;
      else if (img.includes("to left")) t = (rect.right - x) / rect.width;
      t = Math.min(1, Math.max(0, t));
      return stops.length === 1 ? stops[0] : mix(stops[0], stops[stops.length - 1], t);
    };
    const ownOpacity = (el: Element) => {
      const value = Number(getComputedStyle(el).opacity);
      return Number.isFinite(value) ? value : 1;
    };
    const out: string[] = [];
    const minimum = 4.5;

    if (which === "blocks") {
      const blocks = [...document.querySelectorAll("[data-testid='timer-block']")];
      const filled = blocks.filter((block) => block.getAttribute("data-state") === "filled");
      const current = blocks.filter((block) => block.getAttribute("data-state") === "current");
      if (filled.length === 0) out.push("no filled green block");
      if (current.length === 0) out.push("no current amber block");
      for (const block of [...filled, ...current]) {
        const label = block.querySelector("[data-testid='timer-block-label']");
        const fill = block.querySelector("[data-testid='timer-block-fill']");
        if (!(label instanceof HTMLElement) || !(fill instanceof HTMLElement)) {
          out.push("block is missing its label or fill");
          continue;
        }
        const labelColor = parse(getComputedStyle(label).color);
        if (!labelColor) continue;
        const blockRect = block.getBoundingClientRect();
        const fillRect = fill.getBoundingClientRect();
        const base = paintUnder(block);
        let worst = Infinity;
        for (const fx of [0.35, 0.5, 0.65]) {
          for (const fy of [0.4, 0.5, 0.6]) {
            const x = blockRect.left + blockRect.width * fx;
            const y = blockRect.top + blockRect.height * fy;
            const onFill = fillRect.height > 1
              && x >= fillRect.left && x <= fillRect.right
              && y >= fillRect.top && y <= fillRect.bottom;
            let bg = base;
            if (onFill) {
              const stop = stopAt(fill, x, y);
              if (stop) bg = over({ ...stop, a: stop.a * ownOpacity(fill) }, base);
            }
            worst = Math.min(worst, ratio(over(labelColor, bg), bg));
          }
        }
        const text = (label.textContent || "").trim();
        if (worst < minimum) {
          out.push(`${block.getAttribute("data-state")} block "${text}" ${worst.toFixed(2)}:1`);
        }
      }
      return out;
    }

    // The specified custom property can be hex (`#000`). Resolve it the way a
    // glyph would: assign it and read the computed color.
    const probe = document.createElement("span");
    probe.style.color = "var(--overlay-text)";
    document.body.appendChild(probe);
    const overlay = parse(getComputedStyle(probe).color);
    probe.remove();
    if (!overlay) {
      out.push("could not read --overlay-text");
      return out;
    }
    let measuredClear = 0;
    let measuredThinking = 0;
    for (const segment of document.querySelectorAll("[data-fill='clear'], [data-fill='thinking']")) {
      const rect = segment.getBoundingClientRect();
      if (rect.width < 2 || rect.height < 2) continue;
      const kindName = segment.getAttribute("data-fill");
      if (kindName === "clear") measuredClear += 1;
      if (kindName === "thinking") measuredThinking += 1;
      const backdrop = paintUnder(segment.parentElement);
      let worst = Infinity;
      for (const t of [0.1, 0.5, 0.9]) {
        const stop = stopAt(segment, rect.left + rect.width * t, rect.top + rect.height * 0.5);
        if (!stop) continue;
        const bg = over({ ...stop, a: stop.a * ownOpacity(segment) }, backdrop);
        worst = Math.min(worst, ratio(over(overlay, bg), bg));
      }
      if (!Number.isFinite(worst)) out.push(`history ${kindName} fill could not be sampled`);
      else if (worst < minimum) out.push(`history ${kindName} fill ${worst.toFixed(2)}:1 under --overlay-text`);
    }
    if (measuredClear === 0) out.push("no measurable history green fill");
    if (measuredThinking === 0) out.push("no measurable history amber fill");
    return out;
  }, kind);
  expect(problems, "overlay text on light green and amber fills").toEqual([]);
}

async function shoot(page: Page, screen: string, widthName: keyof typeof WIDTHS) {
  mkdirSync(OUT_DIR, { recursive: true });
  await page.waitForLoadState("networkidle");
  // Let mount fades and the theme transition finish, or the capture shows
  // half-faded content that is not the light palette's real contrast.
  // Only finite animations: the pulse keyframes repeat forever and never finish.
  await page.evaluate(() =>
    Promise.all(
      document
        .getAnimations()
        .filter((a) => a.effect?.getComputedTiming().iterations !== Infinity)
        .map((a) => a.finished.catch(() => undefined)),
    ),
  );
  await page.screenshot({
    path: path.join(OUT_DIR, `${screen}-${widthName}-light.png`),
    fullPage: true,
  });
}

for (const [widthName, viewport] of Object.entries(WIDTHS) as Array<
  [keyof typeof WIDTHS, (typeof WIDTHS)[keyof typeof WIDTHS]]
>) {
  test.describe(`#1195 light mode @ ${widthName}`, () => {
    test.beforeEach(async ({ page }) => {
      await page.setViewportSize(viewport);
      await forceLight(page);
    });

    test("logged-out auth screen", async ({ page }) => {
      await page.goto("/app");
      await expect(page.getByRole("button", { name: "sign up" })).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "auth", widthName);
    });

    test("home", async ({ page, ensureLoggedIn }) => {
      await ensureLoggedIn();
      await expect(page.getByRole("button", { name: "Begin", exact: true })).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "home", widthName);
    });

    test("session in progress", async ({ page, ensureLoggedIn }) => {
      await ensureLoggedIn();
      await tap(page.getByRole("button", { name: "Begin", exact: true }));
      await tapWithControlReveal(page, page.getByRole("button", { name: /end early/i }));
      // The sit is live until ended: the end-early control is on screen above.
      await expectLightSurface(page);
      await shoot(page, "session", widthName);
    });

    test("completion recap with mood matrix", async ({ page, ensureLoggedIn }) => {
      await ensureLoggedIn();
      await tap(page.getByRole("button", { name: "Begin", exact: true }));
      await tapWithControlReveal(page, page.getByRole("button", { name: /end early/i }));
      await expect(page.getByRole("heading", { name: /Day .* Complete/i })).toBeVisible();
      await expect(page.getByTestId("mood-matrix")).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "completion", widthName);
    });

    test("history with seeded sits", async ({ page, ensureLoggedIn, seedHistorySessions }) => {
      await ensureLoggedIn();
      await seedHistorySessions(8);
      await page.goto("/app/history");
      await expect(page.getByRole("button", { name: "settings" })).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "history", widthName);
      if (widthName === "phone") {
        // Journey bars are the green/amber fills. They carry no glyphs; the
        // check scores --overlay-text against the paint that is actually there.
        await tap(page.getByRole("button", { name: "Session buildup" }));
        await expect(page.locator("[data-fill='clear']").first()).toBeVisible();
        await expectOverlayTextOnFills(page, "history");
      }
    });

    test("public board", async ({ page, ensureLoggedIn }) => {
      await ensureLoggedIn();
      await page.goto("/app/board");
      await expect(page.getByText("contemplative_practitioner")).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "board", widthName);
    });

    test("settings with theme toggle", async ({ page, ensureLoggedIn }) => {
      await ensureLoggedIn();
      await page.goto("/app/settings");
      await expect(page.getByRole("button", { name: /log out/i })).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "settings", widthName);
    });

    test("privacy page", async ({ page }) => {
      await page.goto("/privacy");
      await expect(page.getByRole("heading").first()).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "privacy", widthName);
    });

    test("focus activity picker and timer", async ({ page, ensureLoggedIn }) => {
      await ensureLoggedIn();
      await tap(page.getByRole("button", { name: /focus activity/i }));
      await expect(page.getByRole("dialog", { name: "Choose a focus activity" })).toBeVisible();
      await expect(page.getByRole("heading", { name: "What are you focusing on?" })).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "focus-picker", widthName);
      await tap(page.getByTestId("focus-activity-option-reading"));
      await expect(page.getByRole("timer", { name: "Focus time remaining" })).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "focus-timer", widthName);
    });

    test("focus games setup and in progress", async ({ page, ensureLoggedIn }) => {
      await ensureLoggedIn();
      await tap(page.getByRole("button", { name: /focus games/i }));
      await expect(page.getByRole("dialog", { name: "Focus game" })).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "focus-games", widthName);
      await tap(page.getByRole("button", { name: "Start", exact: true }));
      await expect(page.getByRole("region", { name: "Focus game in progress" })).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "focus-game-playing", widthName);
    });

    test("breath counting", async ({ page, ensureLoggedIn }) => {
      await ensureLoggedIn();
      await tap(page.getByRole("button", { name: /breath counting/i }));
      await expect(page.getByTestId("breath-phase")).toHaveText("tap to begin");
      await expectLightSurface(page);
      await shoot(page, "breath", widthName);
    });

    test("buddy hub and buddy session", async ({ page, ensureLoggedIn }) => {
      await ensureLoggedIn();
      await page.route("**/api/buddy/**", async (route) => {
        const url = new URL(route.request().url());
        const method = route.request().method();
        if (method === "POST" && url.pathname === "/api/buddy/sessions") {
          return route.fulfill({
            status: 200,
            contentType: "application/json",
            body: JSON.stringify({
              session: {
                id: "buddy-light",
                shareToken: "tok",
                sharePath: "/app?buddy=tok",
                durationSeconds: 60,
                scheduledStartAt: null,
                calendarSync: [],
              },
            }),
          });
        }
        if (method === "GET" && url.pathname === "/api/buddy/sessions/buddy-light") {
          const now = new Date().toISOString();
          return route.fulfill({
            status: 200,
            contentType: "application/json",
            body: JSON.stringify({
              snapshot: {
                id: "buddy-light",
                state: "active",
                revision: 1,
                durationSeconds: 60,
                scheduledStartAt: null,
                startedAt: now,
                serverNow: now,
                endsAt: null,
                elapsedSeconds: 0,
                remainingSeconds: 60,
                dailyRoomUrl: null,
                hostUserId: "host",
                isHost: true,
                participants: [{
                  userId: "host",
                  username: "host",
                  isHost: true,
                  ready: true,
                  joinedAt: now,
                  leftAt: null,
                  connected: true,
                  participantCompletedAt: null,
                }],
              },
            }),
          });
        }
        return route.fallback();
      });
      await tap(page.getByRole("button", { name: /meditate with a friend/i }));
      await expect(page.getByRole("heading", { name: "Meditate with a friend" })).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "buddy-hub", widthName);
      await tap(page.getByRole("button", { name: "Start shared session" }));
      await tap(page.getByRole("button", { name: "Enter waiting room" }));
      await expect(page.getByRole("heading", { name: "Shared session" })).toBeVisible();
      await expect(page.getByText(/Video is not available for this session/)).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "buddy-session", widthName);
    });

    test("delete-account confirm", async ({ page, ensureLoggedIn }) => {
      await ensureLoggedIn();
      await page.goto("/app/settings");
      await tap(page.getByTestId("delete-account-trigger"));
      await expect(page.getByTestId("delete-account-confirm")).toBeVisible();
      await expect(page.getByRole("button", { name: "Cancel", exact: true })).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "delete-account", widthName);
    });

    test("offline indicator from the cached identity", async ({ page, ensureLoggedIn }) => {
      await ensureLoggedIn();
      await expect.poll(() => page.evaluate(() => localStorage.getItem("stillpoint_cached_user_v1"))).not.toBeNull();
      // A failed /api/auth/me with a cached identity is what raises the strip.
      // The document still loads; only that request is cut, so no service worker is required.
      await page.route("**/api/auth/me**", (route) => route.abort("internetdisconnected"));
      await page.reload();
      await expect(page.getByTestId("offline-indicator")).toBeVisible();
      await expect(page.getByRole("button", { name: "Begin", exact: true })).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "offline", widthName);
    });

    test("reset-password page", async ({ page }) => {
      await page.goto("/reset-password");
      // Without a token the page shows the email form; wait for it so the
      // field-fill check below inspects a real input, not an empty page.
      await expect(page.getByRole("textbox", { name: "Email" })).toBeVisible();
      await expectLightSurface(page);
      await shoot(page, "reset-password", widthName);
    });
  });
}

test.describe("#1195 System theme follows the OS", () => {
  test.beforeEach(({}, testInfo) => {
    test.skip(testInfo.project.name !== "mobile-chromium-narrow", "light-mode audit runs once");
  });

  test("System with OS light resolves to the light palette", async ({ page, ensureLoggedIn }) => {
    await page.emulateMedia({ colorScheme: "light" });
    await ensureLoggedIn();
    // System carries no data-theme attribute; the media query supplies the palette.
    await expect
      .poll(() => page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue("--bg-rgb").trim()))
      .toBe("250, 247, 242");
    await expect
      .poll(() => page.evaluate(() => document.documentElement.getAttribute("data-theme")))
      .toBeNull();
  });

  test("System with OS dark keeps the dark palette", async ({ page, ensureLoggedIn }) => {
    await page.emulateMedia({ colorScheme: "dark" });
    await ensureLoggedIn();
    await expect
      .poll(() => page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue("--bg-rgb").trim()))
      .toBe("26, 24, 22");
  });
});

test.describe("#1207 light palette persists from the Settings toggle", () => {
  test.beforeEach(({}, testInfo) => {
    test.skip(testInfo.project.name !== "mobile-chromium-narrow", "light-mode audit runs once");
  });

  test("clicking Light, then reloading, keeps the light palette", async ({ page, ensureLoggedIn }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    // OS dark, and no stored choice, so the click is what turns the palette light.
    await page.emulateMedia({ colorScheme: "dark" });
    await ensureLoggedIn();
    await expect
      .poll(() => page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue("--bg-rgb").trim()))
      .toBe("26, 24, 22");
    await page.goto("/app/settings");
    await tap(page.getByRole("radio", { name: "Light" }));
    await expect(page.getByRole("radio", { name: "Light" })).toBeChecked();
    await expect
      .poll(() => page.evaluate(() => document.documentElement.getAttribute("data-theme")))
      .toBe("light");
    await expect
      .poll(() => page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue("--bg-rgb").trim()))
      .toBe("250, 247, 242");
    await page.reload();
    await expect(page.getByRole("radio", { name: "Light" })).toBeChecked();
    await expect
      .poll(() => page.evaluate(() => document.documentElement.getAttribute("data-theme")))
      .toBe("light");
    await expect
      .poll(() => page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue("--bg-rgb").trim()))
      .toBe("250, 247, 242");
    await expect
      .poll(() => page.evaluate(() => window.localStorage.getItem("stillpoint_theme")))
      .toBe("light");
  });
});

test.describe("#1207 filled block labels", () => {
  test.beforeEach(({}, testInfo) => {
    test.skip(testInfo.project.name !== "mobile-chromium-narrow", "light-mode audit runs once");
  });

  test("green and amber block labels stay at 4.5:1", async ({ page, ensureLoggedIn }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await forceLight(page);
    await ensureLoggedIn();
    // Install after sign-in so the login flow uses real timers, and before Begin
    // so the sit's clock starts on the fake timeline.
    await page.clock.install();
    await tap(page.getByRole("button", { name: "Begin", exact: true }));
    await expect(page.getByRole("button", { name: /end early/i })).toBeVisible();
    await page.clock.fastForward(15_000);
    await expect.poll(() => page.locator("[data-state='filled']").count()).toBeGreaterThan(0);
    await expect.poll(() => page.locator("[data-state='current']").count()).toBeGreaterThan(0);
    await expectOverlayTextOnFills(page, "blocks");
  });
});
