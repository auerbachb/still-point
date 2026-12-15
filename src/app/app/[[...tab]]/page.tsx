"use client";

import { useState, useEffect, useLayoutEffect, useCallback, useRef } from "react";
import { useParams, useRouter } from "next/navigation";
import type { CalendarSyncResult, User } from "@/lib/api";
import { AuthScreen } from "@/components/AuthScreen";
import { HomeView } from "@/components/HomeView";
import { HabitsView } from "@/components/HabitsView";
import { IntentionsView } from "@/components/IntentionsView";
import { IntentionHomeBanner, IntentionStart } from "@/components/IntentionHome";
import type { Intention } from "@/lib/intentions";
import { SessionView } from "@/components/SessionView";
import { BreathCountView } from "@/components/BreathCountView";
import { FocusActivityView, unlockFocusCompletionAudio } from "@/components/FocusActivityView";
import { FocusGamesView } from "@/components/FocusGamesView";
import { FocusCategoryPicker } from "@/components/FocusCategoryPicker";
import { CompletionScreen } from "@/components/CompletionScreen";
import { HistoryView } from "@/components/HistoryView";
import { ThoughtJournal } from "@/components/ThoughtJournal";
import { PublicBoard } from "@/components/PublicBoard";
import { SettingsView } from "@/components/SettingsView";
import { FriendsView } from "@/components/FriendsView";
import { BuddySessionHub } from "@/components/BuddySessionHub";
import { BuddySessionRoom, type BuddyPersonalRecordPayload } from "@/components/BuddySessionRoom";
import { AppNav } from "@/components/app/AppNav";
import { useIsMobile } from "@/lib/useIsMobile";
import { useOnlineStatus } from "@/lib/useOnlineStatus";
import { OfflineIndicator } from "@/components/OfflineIndicator";
import { suppressedOfflineIndicatorState } from "@/lib/offlineIndicatorCopy";
import { api, ApiError } from "@/lib/api";
import { DEFAULT_TAB, isTab, pathForTab, type Tab } from "@/lib/appTabs";
import { FOCUS_GAME_CATEGORY } from "@/lib/constants";
import type { FocusCategory, SessionType, Track } from "@/lib/constants";
import { combinedDurationForUser, isCombineOffered } from "@/lib/combinedSit";
import { activeRecovery, focusSessionDuration, isDualTrackEligible } from "@/lib/duration";
import type { PracticeDaySit } from "@/lib/sessionCalendar";
import { resetTrackingUnlockOnLogout } from "@/lib/trackingControlPrefs";
import { getWebSessionSyncCoordinator } from "@/lib/offlineSessionQueue";
import { resetSessionStateReports } from "@/lib/web-push-client";
import { clearSuppressDuringSessionPref } from "@/lib/sessionSuppressionPrefs";
import { clearSwRouteDataCache } from "@/lib/swRouteDataCache";
import { NO_RECOVERY, previewNextStandardDuration, recoveryFieldsOf } from "@/lib/userProgression";
import { useAuthBootstrap } from "@/lib/useAuthBootstrap";
import { useDualTrackFork } from "@/lib/useDualTrackFork";
import { useSessionSaveLifecycle, type CompletionData } from "@/lib/useSessionSaveLifecycle";
import { PwaBootstrap } from "@/components/PwaBootstrap";
import {
  buddyInviteJoinDecision,
  overlayHoldsBuddyInvite,
  pathKeepingBuddyInvite,
  type AppOverlay,
} from "@/lib/buddyInviteJoinRouting";

// Transient flows that overlay the active tab without changing the URL.
// "breath" hides nav/header and renders BreathCountView full-screen, matching
// the iOS breath-counting mode (#376). "focus" does the same for the focus
// activity timer (#836). "focusPicker" is the category choice that comes
// before it (#837): a dialog over Home, which stays mounted beneath it.
type Overlay = AppOverlay;

/** A completion-note write for a sit that has a server row: a new note, or
 *  `clearCompletionNote` with no thoughts to delete it (#792). A pending sit
 *  writes through the offline queue instead. */
async function postCompletionNoteBatch(
  data: Pick<CompletionData, "sessionId" | "clientSessionId" | "dayNumber">,
  ownerUserId: string,
  body: { thoughts: Array<{ timeInSession: number; text: string }>; clearCompletionNote?: true },
): Promise<void> {
  const failure = body.clearCompletionNote ? "Failed to clear note" : "Failed to save note";
  const sessionId = data.sessionId
    ?? (data.clientSessionId
      ? await getWebSessionSyncCoordinator().resolvedServerSessionId(data.clientSessionId, ownerUserId)
      : null);
  if (!sessionId) {
    throw new Error(failure);
  }
  const res = await fetch("/api/thoughts/batch", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ sessionId, dayNumber: data.dayNumber, ...body }),
  });
  if (!res.ok) {
    throw new Error(failure);
  }
}

function calendarSyncMessageFromResult(sync: CalendarSyncResult[] | undefined): string | null {
  const item = sync?.[0];
  if (!item) return null;
  if (item.status === "created") return "Added this scheduled sit to your Google Calendar.";
  if (item.status === "skipped") return "Google Calendar is not connected on this account.";
  return "Could not add this sit to Google Calendar, but you joined successfully.";
}

export default function StillPoint() {
  const router = useRouter();
  const params = useParams<{ tab?: string[] }>();
  const rawTab = Array.isArray(params.tab) ? params.tab[0] : undefined;
  const tab: Tab = isTab(rawTab) ? rawTab : DEFAULT_TAB;

  const [overlay, setOverlay] = useState<Overlay | null>(null);
  const [intentionStart, setIntentionStart] = useState<{ ownerId: string; generation: number; start: () => void } | null>(null);
  const [homeIntention, setHomeIntention] = useState<{ ownerId: string; value: Intention | null } | null>(null);
  const [activeSessionType, setActiveSessionType] = useState<SessionType>("standard");
  // #240: which track the in-progress standard sit belongs to.
  const [activeTrack, setActiveTrack] = useState<Track>("primary");
  // #769: the in-progress sit is today's two sits done as one. Every way into a
  // sit sets it, so it never carries over from an earlier sit.
  const [activeCombined, setActiveCombined] = useState(false);
  // #837: what the running focus session is for, set by the picker before the
  // timer opens. The only way into the timer is through the picker.
  const [activeFocusCategory, setActiveFocusCategory] = useState<FocusCategory | null>(null);
  // #837: Home's "Focus activity" button, which Cancel in the picker refocuses.
  const focusActivityButtonRef = useRef<HTMLButtonElement>(null);
  const [buddySessionId, setBuddySessionId] = useState<string | null>(null);
  const [buddyInviteError, setBuddyInviteError] = useState<string | null>(null);
  const [buddyCalendarMessage, setBuddyCalendarMessage] = useState<string | null>(null);
  const buddyInviteInFlight = useRef(false);
  // #990: the overlay as of the last commit, for the invite join to read after its
  // await. Synced in a layout effect so it is current before any later await resumes.
  // #680: the focus game's start screen is not a sit, so it does not hold an invite.
  // Only a game that is actually running does; the overlay alone cannot say which.
  const [focusGamePlaying, setFocusGamePlaying] = useState(false);
  const buddyOverlay: Overlay | null = overlay === "focusGames" && !focusGamePlaying ? null : overlay;
  const overlayRef = useRef<Overlay | null>(buddyOverlay);
  useLayoutEffect(() => {
    overlayRef.current = buddyOverlay;
  }, [buddyOverlay]);
  // #990: a sit or its completion screen holds a `?buddy=` invite until it ends.
  const buddyInviteHeld = overlayHoldsBuddyInvite(buddyOverlay);
  // #666: monotonic session generation. Every async path that adopts a user
  // captures the generation it started in and drops its result if a sign-out —
  // or a *different* sign-in — happened in the meantime. A plain "cancelled"
  // boolean is not enough here: it resets on the next login, so a callback from
  // the previous session could still land and be adopted as the new one.
  // Without this the cache effect in `useAuthBootstrap` would not merely
  // repopulate React state after a logout, it would persist the signed-out
  // account as the offline identity, surviving a reload. Shared with every hook
  // below that adopts state after an await.
  const sessionGeneration = useRef(0);
  // Sits used to decide whether yesterday is still open. Null until a fetch lands.
  const loadedSitsRef = useRef<PracticeDaySit[] | null>(null);
  const isMobile = useIsMobile();
  const isOnline = useOnlineStatus();

  const {
    user,
    setUser,
    userRef,
    authChecked,
    authError,
    runningFromCache,
    refreshUserFromServer,
    retryAuth,
    signIn,
    signOut,
  } = useAuthBootstrap({
    sessionGeneration,
    loadedSitsRef,
    isOnline,
    // Declared below, because it clears state owned by the hooks that follow.
    // The auth hook calls it only from a teardown (a sign-out, an authoritative
    // 401/403/404, or another account replacing this one), never while rendering.
    onAccountTeardown: () => clearAccountScopedLocalState(),
  });

  const {
    tracksDoneToday,
    tracksDoneTodayKnown,
    forkDismissed,
    setForkDismissed,
    refreshTodayTracks,
    handleEnableDualTrack,
    resetForAccount: resetDualTrackFork,
  } = useDualTrackFork({ sessionGeneration, loadedSitsRef, user, userRef, authChecked, setUser });

  const {
    completionData,
    setCompletionData,
    localWriteFailed,
    clearLocalWriteFailed,
    handleSessionComplete,
    handleRetryCompletionSave,
    handleSessionAbandon,
    handleSitScreenClosed,
    handleBreathEnd,
    handleFocusEnd,
  } = useSessionSaveLifecycle({
    sessionGeneration,
    loadedSitsRef,
    user,
    userRef,
    setUser,
    refreshUserFromServer,
    refreshTodayTracks,
    setOverlay,
  });

  // #947: while a pending sit's completion screen is open, its note writes go
  // through the queue row, so the return-home prune — in this tab or another —
  // must keep that row. Returning home takes the hold and lets it go once the
  // screen's writes settle; any other way out (sign-out, a new sit) lets it go
  // on close.
  const completionRowHold = useRef<(() => void) | null>(null);
  // #982: a parked sit's note writes go through its row too, and a retry from
  // another tab's History can sync it — after which a prune there would drop it.
  const heldClientSessionId =
    overlay === "complete" && (completionData?.isPendingSync || completionData?.parkedReason != null)
      ? completionData.clientSessionId
      : null;
  useEffect(() => {
    if (!heldClientSessionId) return;
    const release = getWebSessionSyncCoordinator().holdRowOpen(heldClientSessionId);
    completionRowHold.current = release;
    return () => {
      if (completionRowHold.current !== release) return;
      completionRowHold.current = null;
      release();
    };
  }, [heldClientSessionId]);

  const clearAccountScopedLocalState = () => {
    setIntentionStart(null);
    setHomeIntention(null);
    resetDualTrackFork();
    // #703: the not-stored warning is about one account's sit. Left set, the
    // next user to go offline on this device sees a red strip for a failure
    // that was never theirs. Mirrored by `AppViewModel.didLogout` on iOS.
    clearLocalWriteFailed();
    resetTrackingUnlockOnLogout();
    // #709: the suppression mirror is one localStorage key for the whole browser,
    // so leaving it set hands this account's "During sessions: off" to whoever
    // signs in next — and that account then never reports its sit to the server
    // and gets banners mid-sit. Dropping it restores the silent default until
    // their own preference arrives.
    clearSuppressDuringSessionPref();
    // #709: the report queue is account-scoped for the same reason, so it is
    // dropped here rather than at the one call site that used to do it. Every
    // teardown reaches this helper — an explicit sign-out, an authoritative
    // 401/403/404, and another account replacing this one (#868) — and a report
    // still queued under this account would otherwise survive the last two and
    // drain under the next account's cookie.
    resetSessionStateReports();
    // #967: the worker's stored route data was rendered for this account, so an
    // offline move under the next one must not be answered with it.
    void clearSwRouteDataCache();
    // #868: whatever the previous account had open goes with it, here rather than
    // in the sign-out handler that used to close it. A sit, its completion screen
    // and a buddy room act as whoever is signed in now, so left open when another
    // account replaces this one they would save and post as that account. A save
    // that the teardown's generation bump drops would also leave its ended sit on
    // screen, with nothing left to close it.
    buddyInviteInFlight.current = false;
    setBuddySessionId(null);
    setBuddyCalendarMessage(null);
    setOverlay(null);
    setCompletionData(null);
  };

  // Redirect legacy `?view=` deep links and unknown tab slugs to their routes.
  useEffect(() => {
    if (!user || !authChecked) return;
    const params = new URLSearchParams(window.location.search);
    const viewParam = params.get("view");
    if (viewParam === "settings") {
      router.replace(pathForTab("settings"));
      return;
    }
    if (viewParam === "friends") {
      router.replace(pathForTab("friends"));
      return;
    }
    // Unknown slug (e.g. /app/garbage) falls back to Progress.
    if (rawTab !== undefined && !isTab(rawTab)) {
      router.replace(pathForTab(DEFAULT_TAB));
    }
  }, [user, authChecked, rawTab, router]);

  // Deep link to auto-start a sit, e.g. /app?session=quick from the failure-reason
  // log page's post-save CTA (#441). Consume the param so a refresh won't re-trigger.
  useEffect(() => {
    if (!user || !authChecked) return;
    const sessionParam = new URLSearchParams(window.location.search).get("session");
    if (sessionParam !== "quick" && sessionParam !== "standard") return;
    // A catch-all segment change remounts this page. Keep the start request
    // until the canonical Home route is mounted, then open and consume it.
    if (rawTab === undefined) {
      const pending = new URLSearchParams({ session: sessionParam });
      const invite = new URLSearchParams(window.location.search).get("buddy")?.trim();
      if (invite) pending.set("buddy", invite);
      router.replace(`${pathForTab(DEFAULT_TAB)}?${pending.toString()}`);
      return;
    }
    setActiveSessionType(sessionParam);
    // #240: this deep-link path bypasses handleBegin, which normally sets the
    // track explicitly — without this, a stale `second` track from an earlier
    // interaction would incorrectly attribute this auto-started sit.
    setActiveTrack("primary");
    // #769: nor may a combined flag left from an earlier sit add Track Two's length.
    setActiveCombined(false);
    setOverlay("session");
    // #990: a `?buddy=` invite in the same link waits for this sit, so it survives the
    // param consumption; the invite effect joins once the sit ends.
    router.replace(
      pathKeepingBuddyInvite(
        rawTab && isTab(rawTab) ? pathForTab(rawTab) : pathForTab(DEFAULT_TAB),
        window.location.search,
      ),
    );
  }, [user, authChecked, rawTab, router]);

  useEffect(() => {
    if (!user || !authChecked || buddyInviteInFlight.current) return;
    // #990: an invite that arrives during a sit waits for it to end. `?buddy=` stays
    // in the URL, and this effect runs again when `buddyInviteHeld` clears.
    if (buddyInviteHeld) return;
    const params = new URLSearchParams(window.location.search);
    const raw = params.get("buddy")?.trim();
    if (!raw) return;
    // The sit deep-link effect above has scheduled its overlay for the next
    // render. Do not navigate away before that overlay can hold the invite.
    const pendingSit = params.get("session");
    if (pendingSit === "quick" || pendingSit === "standard") return;
    // Changing catch-all route segments remounts this page. Join on the Buddy
    // route so the accepted room ID survives consuming the query parameter.
    if (rawTab !== "buddy") {
      router.replace(pathKeepingBuddyInvite(pathForTab("buddy"), window.location.search));
      return;
    }

    buddyInviteInFlight.current = true;
    let cancelled = false;

    (async () => {
      try {
        const { sessionId, calendarSync } = await api.joinBuddySession(raw);
        // #990: a sit may have started while the request was in flight. Routing
        // would close it, so the answer is dropped and the invite stays in the URL;
        // the join after the sit ends is a rejoin the server accepts.
        const decision = buddyInviteJoinDecision({ cancelled, overlay: overlayRef.current });
        if (decision === "stale") return;
        if (decision === "deferForSession") {
          buddyInviteInFlight.current = false;
          return;
        }
        setBuddyInviteError(null);
        setBuddyCalendarMessage(calendarSyncMessageFromResult(calendarSync));
        setBuddySessionId(sessionId);
        // #769: a buddy sit is never combined.
        setActiveCombined(false);
        setOverlay(null);
        buddyInviteInFlight.current = false;
        router.replace(pathForTab("buddy"));
      } catch (e) {
        if (!cancelled) {
          buddyInviteInFlight.current = false;
          setBuddyInviteError(
            e instanceof ApiError ? e.message : "Could not open that buddy invite.",
          );
          // Strip the consumed invite token from whatever tab URL we are on.
          router.replace(rawTab && isTab(rawTab) ? pathForTab(rawTab) : pathForTab(DEFAULT_TAB));
        }
      }
    })();

    return () => {
      cancelled = true;
      buddyInviteInFlight.current = false;
    };
  }, [user, authChecked, rawTab, router, buddyInviteHeld]);

  // Reset scroll to the top whenever the active view changes. Without this,
  // opening a session/overlay from a scrolled tab (e.g. the long Home page)
  // inherits the old scroll offset and lands mid-screen, hiding the timer at
  // the top of the session view (#473 P2).
  // Only scroll when an overlay OPENS (becomes non-null); closing an overlay
  // should restore the underlying tab's scroll position, not reset it.
  // #837: the focus picker is a fixed layer over Home, which keeps its place
  // beneath it, so Cancel lands the person exactly where they were.
  useEffect(() => {
    if (typeof window !== "undefined" && overlay !== null && overlay !== "focusPicker") {
      window.scrollTo(0, 0);
    }
  }, [overlay]);
  useEffect(() => {
    if (typeof window !== "undefined") {
      window.scrollTo(0, 0);
    }
  }, [tab, buddySessionId]);

  // Keep transient state in sync with the URL. Browser back/forward (and any
  // other navigation) changes the active tab via useParams without touching
  // React state, so clear the session/completion overlay and drop any stale
  // buddy room when we land on a different tab. This runs only when `tab`
  // actually changes, so it never interferes with starting a session/overlay
  // on the current tab.
  useEffect(() => {
    setOverlay(null);
    setIntentionStart(null);
    if (tab !== "buddy") {
      setBuddySessionId(null);
    }
  }, [tab]);

  const goToTab = useCallback(
    (next: Tab) => {
      setOverlay(null);
      setIntentionStart(null);
      router.push(pathForTab(next));
    },
    [router],
  );

  const handleLogin = (userData: User) => {
    // Intentionally do not navigate: keep the current URL so deep-link state
    // (e.g. /app?buddy=<token> or a deep-linked tab) survives sign-in and the
    // buddy-invite / ?view= effects above can still consume it.
    signIn(userData);
    setOverlay(null);
  };

  // #769: `combined` starts today's two sits as one, which is always a standard
  // sit on the primary track. Every other start leaves it false.
  const queueIntentionStart = (start: () => void) => {
    if (!user) return;
    setIntentionStart({ ownerId: user.id, generation: sessionGeneration.current, start });
  };

  const handleBegin = (
    sessionType: SessionType = "standard",
    track: Track = "primary",
    { combined = false }: { combined?: boolean } = {},
  ) => {
    queueIntentionStart(() => {
      setActiveSessionType(combined ? "standard" : sessionType);
      setActiveTrack(combined ? "primary" : track);
      setActiveCombined(combined);
      setOverlay("session");
    });
  };

  const handleBuddyExit = useCallback(() => {
    setBuddySessionId(null);
    setBuddyCalendarMessage(null);
    setBuddyInviteError(null);
    setOverlay(null);
    router.push(pathForTab(DEFAULT_TAB));
  }, [router]);

  const handleBuddyPersonalRecordComplete = useCallback((data: BuddyPersonalRecordPayload) => {
    setBuddySessionId(null);
    setBuddyCalendarMessage(null);
    setCompletionData({
      sessionId: data.sessionId,
      clientSessionId: null,
      isPendingSync: false,
      // The buddy room records this sit server-side; it never touches the queue.
      notStored: false,
      parkedReason: null,
      dayNumber: data.dayNumber,
      sessionType: "standard",
      // Buddy sits always count toward the primary track (#240).
      track: "primary",
      duration: data.duration,
      bonusSeconds: 0,
      clearPercent: data.clearPercent,
      thoughtCount: data.thoughtCount,
      thoughts: data.thoughts,
      nextDuration: previewNextStandardDuration("standard", true, "primary", user),
    });
    setOverlay("complete");
    refreshUserFromServer();
    void refreshTodayTracks();
  }, [user, setCompletionData, refreshTodayTracks, refreshUserFromServer]);

  const inBuddyRoom = tab === "buddy" && !!buddySessionId;
  const isImmersive = overlay === "session" || overlay === "breath" || overlay === "focus" || overlay === "focusGames" || inBuddyRoom;

  // Loading state
  if (!authChecked) {
    return (
      <div style={{
        minHeight: "100%", display: "flex", alignItems: "center", justifyContent: "center",
        fontFamily: "var(--font-serif)",
      }}>
        <div style={{
          fontSize: "42px", fontWeight: 300, fontStyle: "italic",
          color: "var(--fg-4)", animation: "breathe 4s ease-in-out infinite",
        }}>
          Still Point
        </div>
      </div>
    );
  }

  if (authError) {
    return (
      <>
        <PwaBootstrap ownerUserId={null} />
        <div style={{
        minHeight: "100%", display: "flex", flexDirection: "column",
        alignItems: "center", justifyContent: "center",
        gap: "var(--s3)",
        fontFamily: "var(--font-serif)",
        padding: "40px 20px",
        textAlign: "center",
      }}>
        <div style={{ fontSize: "28px", fontStyle: "italic", color: "var(--fg)" }}>
          Still Point
        </div>
        <p style={{ maxWidth: "44ch", color: "var(--fg-2)", lineHeight: 1.5 }}>
          {authError}
        </p>
        <button
          type="button"
          onClick={retryAuth}
          style={{
            border: "1px solid var(--border-2)",
            background: "transparent",
            color: "var(--fg)",
            borderRadius: "999px",
            padding: "10px 16px",
            cursor: "pointer",
            fontFamily: "var(--font-mono)",
            fontSize: "12px",
            letterSpacing: "0.08em",
            textTransform: "uppercase",
          }}
        >
          Retry
        </button>
      </div>
      </>
    );
  }

  // Not logged in
  if (!user) {
    return (
      <>
        <PwaBootstrap ownerUserId={null} />
        <div style={{
        minHeight: "100%", display: "flex", flexDirection: "column",
        alignItems: "center", justifyContent: "center",
        fontFamily: "var(--font-serif)",
        padding: "40px 20px",
      }}>
        <AuthScreen onLogin={handleLogin} />
      </div>
      </>
    );
  }

  const userRecovery = recoveryFieldsOf(user);

  // #666: the strip is hidden in immersive flows for the same reason the nav and
  // header are — nothing competes with a sit.
  //
  // #717: outside those flows the strip is no longer a connectivity surface. A
  // refused IndexedDB write is not an offline condition, and `handleBreathEnd`
  // and `handleSessionAbandon` have no completion screen to say so on, so the
  // strip has to raise itself for a failed write whether or not the network is
  // up. `suppressedOfflineIndicatorState` applies the immersive and
  // completion-owns gates, then `offlineIndicatorStateFor` owns the remaining
  // rule and the copy that goes with it — `null` is the one combination with
  // nothing to say.
  // #717 (review): the completion overlay is *not* immersive, so a sit that was
  // refused would raise this strip on top of `CompletionScreen`'s own
  // `completion-not-stored` alert — two danger-token surfaces for one loss. The
  // strip is the weaker of the two: it only states the loss, while the alert
  // states it and carries the retry that can still recover the sit, so while
  // that alert is up it owns the message. Suppressed whole rather than
  // downgraded to `offlineSavedProgress`, because that string re-makes the
  // "saved and upload when you reconnect" promise #703 withdrew.
  const completionOwnsNotStored = overlay === "complete" && completionData?.notStored === true;

  const offlineIndicatorState = suppressedOfflineIndicatorState({
    isImmersive,
    completionOwnsNotStored,
    offline: runningFromCache,
    sitNotStored: localWriteFailed,
  });

  const welcomeHeader = !isImmersive && !(overlay === "complete" && isMobile) ? (
    <div style={{
      fontFamily: "var(--font-mono)",
      fontSize: "12px", color: "var(--fg-3)",
      letterSpacing: "0.12em",
      fontWeight: 400,
      textAlign: "center",
      paddingTop: isMobile ? "var(--s1)" : "var(--s5)",
      marginBottom: "var(--s4)",
    }}>
      <span style={{ textTransform: "uppercase" }}>Welcome, </span>{user.username}
    </div>
  ) : null;

  // Logged in
  return (
    <>
      <PwaBootstrap ownerUserId={user.id} onSynced={refreshUserFromServer} />
      <div style={{
      minHeight: "100%",
      display: "grid",
      gridTemplateRows: isImmersive ? "1fr" : "auto 1fr auto",
      // Immersive flows (session/breath/buddy) can exceed the viewport on small
      // phones; centering would clip the timer off the top with no way to scroll
      // up to it. Pin them to the top so the timer is always visible (#473 P2).
      // The completion overlay can also overflow on mobile with its note and
      // mood grid; centering would clip content above the viewport and push
      // the Return button behind the fixed bottom nav (#479). Use "start" on
      // mobile so the bottom padding reliably clears the nav.
      alignItems: (isImmersive || (overlay === "complete" && isMobile)) ? "start" : "center",
      fontFamily: "var(--font-serif)",
      padding: isMobile
        ? "var(--s4) var(--s3) calc(var(--nav-h) + env(safe-area-inset-bottom, 0px))"
        : "var(--s4) var(--s4)",
    }}>
      {/* Nav */}
      {intentionStart && intentionStart.ownerId === user.id && (
        <IntentionStart key={`${intentionStart.ownerId}:${intentionStart.generation}`} ownerId={user.id}
          fallback={homeIntention?.ownerId === user.id ? homeIntention.value : null}
          onCancel={() => setIntentionStart(null)}
          onBegin={() => {
            const request = intentionStart;
            if (userRef.current?.id !== request.ownerId || sessionGeneration.current !== request.generation) return;
            setIntentionStart(null);
            request.start();
          }} />
      )}
      {!isImmersive && (
        <AppNav activeTab={overlay ? null : tab} isMobile={isMobile} onSelectTab={goToTab} />
      )}

      {/* Welcome header — hidden during the completion overlay on mobile to
          keep the CompletionScreen content above the fixed bottom nav (#479).
          #666: when the offline strip is up, the two share a single grid item.
          This container's rows are `auto 1fr auto`, so an extra top-level child
          would push the tab content out of the `1fr` track and shrink it. */}
      {offlineIndicatorState ? (
        <div>
          <OfflineIndicator state={offlineIndicatorState} />
          {welcomeHeader}
        </div>
      ) : (
        welcomeHeader
      )}

      {buddyInviteError && overlay !== "session" && (
        <div
          role="alert"
          style={{
            maxWidth: "480px",
            width: "100%",
            margin: "0 auto var(--s3)",
            padding: "12px 16px",
            borderRadius: "10px",
            border: "1px solid var(--border-2)",
            background: "var(--surface-1)",
            color: "var(--fg-2)",
            fontSize: "14px",
            lineHeight: 1.45,
            display: "flex",
            flexDirection: "column",
            gap: "var(--s2)",
            alignItems: "stretch",
          }}
        >
          <span>{buddyInviteError}</span>
          <button
            type="button"
            onClick={() => setBuddyInviteError(null)}
            style={{
              alignSelf: "flex-end",
              border: "none",
              background: "transparent",
              color: "var(--fg-3)",
              cursor: "pointer",
              fontSize: "12px",
              fontFamily: "var(--font-mono)",
              letterSpacing: "0.08em",
              textTransform: "uppercase",
              textDecoration: "underline",
            }}
          >
            Dismiss
          </button>
        </div>
      )}

      {/* Transient overlays take precedence over the active tab. */}
      {overlay === "session" && (
        <SessionView
          ownerId={user.id}
          // #240: the second track uses its own day counter and has no recovery ramp.
          currentDay={activeTrack === "second" ? (user.secondTrackDay ?? 1) : user.currentDay}
          recovery={activeTrack === "second" ? NO_RECOVERY : userRecovery}
          sessionType={activeSessionType}
          track={activeTrack}
          combined={activeCombined}
          secondTrackDay={user.secondTrackDay ?? 1}
          onComplete={handleSessionComplete}
          onAbandon={handleSessionAbandon}
          onScreenClosed={handleSitScreenClosed}
        />
      )}

      {overlay === "breath" && (
        <BreathCountView onEnd={handleBreathEnd} />
      )}

      {/* #680: the focus game saves as a focus session under the "game" category, so it
          steps the focus goal and reaches History like any focus activity. */}
      {overlay === "focusGames" && (
        <FocusGamesView
          onEnd={(result, gameScore) => handleFocusEnd(result, FOCUS_GAME_CATEGORY, gameScore ?? null)}
          onPlayingChange={setFocusGamePlaying}
        />
      )}

      {overlay === "focusPicker" && (
        <FocusCategoryPicker
          goalSeconds={focusSessionDuration(user.focusActivityDay ?? 1)}
          onChoose={(category) => {
            // The card tap is now the start gesture, so the completion sound
            // is unlocked inside it (#836).
            unlockFocusCompletionAudio();
            setActiveFocusCategory(category);
            setOverlay("focus");
          }}
          onCancel={() => setOverlay(null)}
          returnFocusRef={focusActivityButtonRef}
        />
      )}

      {overlay === "focus" && (
        <FocusActivityView
          goalSeconds={focusSessionDuration(user.focusActivityDay ?? 1)}
          category={activeFocusCategory}
          onEnd={(result) => handleFocusEnd(result, activeFocusCategory)}
        />
      )}

      {overlay === "complete" && completionData && (
        <CompletionScreen
          dayNumber={completionData.dayNumber}
          sessionType={completionData.sessionType}
          duration={completionData.duration}
          bonusSeconds={completionData.bonusSeconds}
          clearPercent={completionData.clearPercent}
          thoughtCount={completionData.thoughtCount}
          thoughts={completionData.thoughts}
          nextDuration={completionData.nextDuration}
          notStored={completionData.notStored}
          parkedReason={completionData.parkedReason}
          // #703: only offered while the sit is nowhere; it reuses the original
          // client id, so a retry can never produce a second sit.
          onRetrySave={completionData.notStored ? handleRetryCompletionSave : undefined}
          onReturn={(writesSettled) => {
            const releaseRow = completionRowHold.current;
            completionRowHold.current = null;
            setOverlay(null);
            // #990: an invite that waited for this sit rides along, so the join
            // effect opens the buddy room once the completion screen closes.
            router.push(pathKeepingBuddyInvite(pathForTab(DEFAULT_TAB), window.location.search));
            refreshUserFromServer();
            // #947: as iOS's returnHome() does, upload what is owed and drop the
            // rows of sits that owe nothing more. Only now, with the screen closed
            // and its note writes settled: they find a pending sit by its row.
            // Skipped if the account changed meanwhile. A row some completion
            // screen still holds, in any tab, stays for a later return home.
            const ownerUserId = user.id;
            const generation = sessionGeneration.current;
            void writesSettled
              .then(() => {
                releaseRow?.();
                return getWebSessionSyncCoordinator().flushAndPruneCompleted(
                  ownerUserId,
                  () => sessionGeneration.current === generation,
                );
              })
              .then((syncedCount) => {
                if (syncedCount > 0 && sessionGeneration.current === generation) refreshUserFromServer();
              })
              .catch((error) => {
                console.error("Failed to prune the offline session queue:", error);
              });
          }}
          // #703: with nothing stored there is no queue entry to append a note to
          // and no session to post one against, so the field is not offered.
          onSaveNote={completionData.clientSessionId && user && !completionData.notStored ? async (text: string) => {
            // #982: a parked sit has no server row to post to either; its note
            // is kept with it in the queue and goes up with a retry.
            if (completionData.isPendingSync || completionData.parkedReason !== null) {
              await getWebSessionSyncCoordinator().replaceEndNote(
                completionData.clientSessionId!,
                user.id,
                text,
              );
              return;
            }
            await postCompletionNoteBatch(completionData, user.id, {
              thoughts: [{ timeInSession: -1, text }],
            });
          } : undefined}
          // #792: emptying a saved note deletes it. Same gate and same two paths
          // as the save: the queue while the sit is pending, the server after.
          onClearNote={completionData.clientSessionId && user && !completionData.notStored ? async () => {
            // #982: a parked sit has no server row to post to either; its note
            // is kept with it in the queue and goes up with a retry.
            if (completionData.isPendingSync || completionData.parkedReason !== null) {
              await getWebSessionSyncCoordinator().clearEndNote(
                completionData.clientSessionId!,
                user.id,
              );
              return;
            }
            await postCompletionNoteBatch(completionData, user.id, {
              thoughts: [],
              clearCompletionNote: true,
            });
          } : undefined}
          onSaveMoodMatrix={completionData.sessionId && !completionData.isPendingSync && completionData.parkedReason === null ? async (matrix) => {
            await api.updateSessionMoodMatrix(completionData.sessionId!, { moodMatrix: matrix });
          } : undefined}
          onClearMoodMatrix={completionData.sessionId && !completionData.isPendingSync && completionData.parkedReason === null ? async () => {
            await api.updateSessionMoodMatrix(completionData.sessionId!, { moodMatrix: null });
          } : undefined}
          compact={isMobile}
        />
      )}

      {/* Tab content (rendered when no transient overlay is active). Home also
          stays mounted under the focus picker (#837), so Cancel returns to it
          as it was: same scroll, focus back on the button that opened it. */}
      {(!overlay || overlay === "focusPicker") && tab === "progress" && (
        <HomeView
          currentDay={user.currentDay}
          aphorismsEnabled={user.aphorismsEnabled}
          recovery={userRecovery}
          dualTrackEnabled={user.dualTrackEnabled ?? false}
          secondTrackDay={user.secondTrackDay ?? 1}
          dualTrackEligible={isDualTrackEligible(user.currentDay) && !forkDismissed}
          primaryDoneToday={tracksDoneToday.primary}
          secondDoneToday={tracksDoneToday.second}
          // #895: from the same done-today flags as the badges above, once a
          // refresh has answered. Before that, while one is in flight and after a
          // failed one, they read "neither done", and a combined sit could then
          // move a track that was already done today a second time.
          combineOffered={tracksDoneTodayKnown && isCombineOffered({
            dualTrackEnabled: user.dualTrackEnabled ?? false,
            primaryDoneToday: tracksDoneToday.primary,
            secondDoneToday: tracksDoneToday.second,
            recoveryActive: activeRecovery(userRecovery) !== null,
          })}
          combinedDuration={combinedDurationForUser(user.currentDay, user.secondTrackDay ?? 1)}
          onCombineSessions={() => handleBegin("standard", "primary", { combined: true })}
          onBegin={() => handleBegin("standard", "primary")}
          onBeginSecond={() => handleBegin("standard", "second")}
          onEnableDualTrack={handleEnableDualTrack}
          onDismissFork={() => setForkDismissed(true)}
          onQuickBegin={() => handleBegin("quick")}
          onBreath={() => queueIntentionStart(() => setOverlay("breath"))}
          onFocusGames={() => setOverlay("focusGames")}
          onHabits={() => router.push(pathForTab("habits"))}
          onIntentions={() => router.push(pathForTab("intentions"))}
          intentionBanner={<IntentionHomeBanner key={user.id} ownerId={user.id} onSelected={value => setHomeIntention({ ownerId: user.id, value })} />}
          focusActivityDay={user.focusActivityDay ?? 1}
          onFocusActivity={() => setOverlay("focusPicker")}
          focusActivityButtonRef={focusActivityButtonRef}
          onBuddy={() => {
            setBuddySessionId(null);
            setBuddyCalendarMessage(null);
            setBuddyInviteError(null);
            goToTab("buddy");
          }}
        />
      )}

      {!overlay && tab === "buddy" && !buddySessionId && (
        <BuddySessionHub
          onEnterSession={(id, calendarSync) => {
            setBuddyCalendarMessage(calendarSyncMessageFromResult(calendarSync ?? undefined));
            setBuddySessionId(id);
            // #769: a buddy sit is never combined.
            setActiveCombined(false);
          }}
          onBack={handleBuddyExit}
        />
      )}

      {!overlay && tab === "buddy" && buddySessionId && (
        <BuddySessionRoom
          sessionId={buddySessionId}
          currentUserId={user.id}
          calendarMessage={buddyCalendarMessage}
          onExit={handleBuddyExit}
          onPersonalRecordComplete={handleBuddyPersonalRecordComplete}
          dualTrackEnabled={!!user.dualTrackEnabled}
        />
      )}

      {!overlay && tab === "history" && (
        <HistoryView
          ownerUserId={user.id}
          onParkedSitSynced={refreshUserFromServer}
          currentDay={user.currentDay}
          recovery={userRecovery}
          username={user.username}
          dualTrackEnabled={!!user.dualTrackEnabled}
        />
      )}

      {!overlay && tab === "journal" && (
        <ThoughtJournal key={user.id} username={user.username} />
      )}

      {!overlay && tab === "board" && (
        <PublicBoard currentUsername={user.username} />
      )}

      {!overlay && tab === "friends" && <FriendsView />}
      {!overlay && tab === "habits" && <HabitsView key={user.id} />}
      {!overlay && tab === "intentions" && <IntentionsView key={user.id} ownerId={user.id} />}

      {!overlay && tab === "settings" && (
        <SettingsView
          user={user}
          onTogglePublic={(isPublic) =>
            setUser((prev) => (prev ? { ...prev, isPublic } : prev))
          }
          onToggleAphorisms={(aphorismsEnabled) =>
            setUser((prev) => (prev ? { ...prev, aphorismsEnabled } : prev))
          }
          onUsernameChange={(username) =>
            setUser((prev) => (prev ? { ...prev, username } : prev))
          }
          // The account teardown closes the buddy room and any overlay (#868).
          onLogout={signOut}
        />
      )}
    </div>
    </>
  );
}
