# StillPoint iOS UI Tests — Launch environment

The app reads these launch environment keys in UI test mode. `makeApp` in [`Helpers/XCTestCase+StillPointUITest.swift`](Helpers/XCTestCase+StillPointUITest.swift) sets most of them on every launch; `SnapshotTests` sets its own. Overview and run instructions: [`README.md`](README.md).

Add a new knob as one row in the table that fits, naming the issue that added it.

## Mode and store

| Key | Effect |
|-----|--------|
| `SP_UI_TEST_MODE=1` | Turns on UI test mode (fake backend, fixture data). |
| `SP_UI_TEST_RESET_STORE=1` | Start each test from a deterministic fixture store. |
| `SP_UI_TEST_SEED_AUTH=1` | Boot an already-authenticated fixture user. |
| `SP_UI_TEST_SNAPSHOT_SEED=1` | Fastlane snapshot lane — canned sessions, thoughts, and practitioners board for marketing captures. Use with `SP_UI_TEST_RESET_STORE=1` on first launch. |

## Session timing

| Key | Effect |
|-----|--------|
| `SP_UI_TEST_SESSION_SECONDS=<int>` | Short deterministic session duration. |
| `SP_UI_TEST_TIMER_MULTIPLIER=<double>` | Accelerate the timer without changing UI copy. |

## Boot destination

| Key | Effect |
|-----|--------|
| `SP_UI_TEST_FORCE_START_SESSION=1` | Boot an authenticated launch straight into a standard session. |
| `SP_UI_TEST_FORCE_BREATH_COUNTING=1` | Boot directly to the breath counting screen. |
| `SP_UI_TEST_FORCE_BUDDY_HUB=1` | Boot directly to the buddy session hub. |
| `SP_UI_TEST_FORCE_FOCUS_GAME=1` | #1192: boot directly to the grid-tap focus game and start it (grid, countdown and End on screen). |
| `SP_UI_TEST_FORCE_SETTINGS_TAB=1` | Boot to the Settings tab in the main shell. Wins over `SP_UI_TEST_FORCE_PROGRESS_TAB` when both are set. |
| `SP_UI_TEST_FORCE_PROGRESS_TAB=1` | Boot to the Progress tab in the main shell. |
| `SP_UI_TEST_APP_BLOCKING_SELECTED=1` | Report app blocking as authorized with one app selected, so app gate settings render their selected state. |

## Failure simulation

| Key | Effect |
|-----|--------|
| `SP_UI_TEST_FORCE_LAUNCH_OFFLINE=1` | Simulate a failed API / airplane mode on launch. |
| `SP_UI_TEST_FORCE_TOKEN_EXPIRED=1` | Simulate an expired token during the cold-start auth check. |
| `SP_UI_TEST_FORCE_SESSIONS_FAILURE=1` | `getSessions` and `getTracksDoneToday` fail with a 503 on every call. |
| `SP_UI_TEST_FORCE_SESSIONS_FAILURE=once` | #957: only the first `getSessions` call in the launch fails with a 503, so History's Retry can load; `getTracksDoneToday` does not fail in this mode. |
| `SP_UI_TEST_FORCE_CREATE_SESSION_FAILURE=1` | #875: every `createSession` fails as a dead network does, so a completed sit stays pending sync. To reconnect, relaunch with this off, `SP_UI_TEST_RESET_STORE=0` and no account-state seed: the persisted fake backend and offline queue carry over and the launch flushes the queue (#1076 scenario 3). |
| `SP_UI_TEST_FORCE_USERNAME_CONFLICT=1` | Simulate a username taken on Settings save. |

## Account state (#1199)

These replace the persisted store with a fixture in the named state, so the seed applies on every launch. They're counted back from the practice day (the business clock, which is the device clock unless `SP_UI_TEST_NOW` sets it, with the 6:00 grace rule), and the store's `me()` answers with the seeded recovery ramp. The clock and buddy-invite seeds are below (#1204).

| Key | Effect |
|-----|--------|
| `SP_UI_TEST_DUAL_TRACK=1` | Dual-track account past the fork (day 56) with both tracks due: Track Two on, no sit today, one Track One and one Track Two sit yesterday. |
| `SP_UI_TEST_DUAL_TRACK_PRIMARY_DONE=1` | As above with a completed Track One sit today, so only Track Two is due. Wins over `SP_UI_TEST_DUAL_TRACK`. |
| `SP_UI_TEST_RECOVERY_RAMP=1` | Active recovery ramp (step 2 of 3) back to the open day: day 3, or day 56 with dual track. The last completed Track One sit is four days back, so it reads as a missed-day gap. |
| `SP_UI_TEST_YESTERDAY_DONE=1` | #1204: single-track account (day 3) with completed Track One sits yesterday and the day before. Pair it with `SP_UI_TEST_NOW` to open at a known time of day. |
| `SP_UI_TEST_FOCUS_HISTORY=1` | Four completed web-logged focus sessions over the last four days, numbered from focus day 1: reading, writing, one with no category, and a 15-minute listening one (#949). The user's focus day is 5, the next one due. |

With `SP_UI_TEST_DUAL_TRACK=1` or `SP_UI_TEST_DUAL_TRACK_PRIMARY_DONE=1` (exactly `1`), Home also shows the "Combine today's sits" action when the account is offered it (#1215). Every other UI-test launch still hides it, as before, so it cannot push the Begin buttons off screen in existing tests. No new flag: the seeds above are the switch.

The seed code is `UITestStore+StateSeeds.swift` in `StillPointShared`. It is read only when `SP_UI_TEST_MODE=1`, the same guard as every other `SP_UI_TEST_*` flag.

## Business clock (#1204)

Business dates (the practice day, the 6:00 grace cutoff, History's today, widget snapshot days) read `BusinessClock`. Unset, it is the system clock, so production is unchanged. Timers, audio, network and scheduling keep real time.

| Key | Effect |
|-----|--------|
| `SP_UI_TEST_NOW=<ISO 8601>` | Starts the clock at this instant (`2026-03-10T00:05:00-04:00`, or with no offset, read in `SP_UI_TEST_TIME_ZONE`). It then advances in real time, so a sit still runs its real length. Use `T00:05:00` for just after local midnight and `T06:00:00` for the cutoff. |
| `SP_UI_TEST_TIME_ZONE=<identifier>` | Zone local days are read in (`America/New_York`). Applied once at app launch. An unknown identifier is ignored. |

The `uiTest.creditedDay` marker shows the practice day a sit would be stored on right now, or `unsettled` until the account loads. The widget extension keeps the real clock; only the app's snapshot writes follow `SP_UI_TEST_NOW`.

## Buddy invites (#1204)

In UI-test mode the buddy API is a fake (`UITestAPIStore+Buddy.swift`): join, snapshot, ready, leave and cancel work against one waiting-room session with no network. Create, start, meeting token, record-personal-session and the calendars fail with a 501 "not available in the UI-test fake", so they never reach production.

| Key | Effect |
|-----|--------|
| `SP_UI_TEST_BUDDY_HOLD_UNTIL_LOGOUT=1` | Holds the first fake join until the fake logout call releases it, even if the caller cancels. Models a late transport response for #785 without a sleep or real invite. |
| `SP_UI_TEST_BUDDY_INVITE_URL=<url>` | The app receives this link once at launch through `handleIncomingURL`, as a tapped link would. Signed out, the real path holds it until sign-in. |
| `SP_UI_TEST_BUDDY_JOIN_OUTCOME=<outcome>` | `success` (default), `noNetwork` (every join is transient), `noNetworkOnce` (first join transient, then success), `invalid` (404), `expired` (409), `used` (409), `notFriends` (403). Case-insensitive; unknown is `success`. |

The error text shows on Home as `home.buddyInviteError`; a joined invite opens the waiting room (`root.currentView.buddySession`); `uiTest.buddyJoinCount` is how many joins the fake received. `uiTest.buddyJoinFinishedCount` counts completed responses, including failures; the held-join test verifies 0 before logout and 1 after it.

## Account switching

| Key | Effect |
|-----|--------|
| `SP_UI_TEST_HOLD_ME_SECONDS=<double>` | #887: the first `me()` read after the app goes to the background — the scene-activation auth check when it comes back — waits this long before answering, holding the settings queue so a Settings save made meanwhile waits behind it. |
| `SP_UI_TEST_SECOND_ACCOUNT=1` | #887: that held read answers as a second account, `ios_second`, so the app adopts a different account while Settings stays on screen. |

## UI-test-only markers

`RootView` shows a UI-test-only marker, `uiTest.settingsRequestCount`, whose accessibility value is the number of Settings requests the fake backend has received since launch (#887).

`SessionView` carries `session.screenComponentsMarker` (#1215), a 1pt clear element present only when `SP_UI_TEST_MODE=1`, whose accessibility value lists the optional components the session screen renders, from the same resolved visibility that gates them: `blockGrid,progressBar,mindStateBar,statusLabel` in that order with hidden ones left out, or `none`. The status label also has the identifier `session.statusLabel`. These are plain accessibility identifiers, read by `VerificationFlowsUITests`; they change nothing outside UI tests.

## Verification tests (#1215)

`VerificationFlowsUITests.swift` holds the tap-dependent checks of Issues #1076, #754, #949 and #1201 (`testIssue<N>_...`). No CI lane lists them, so run them by name:

```bash
xcodebuild test -project ios/StillPoint.xcodeproj -scheme StillPoint \
  -destination 'platform=iOS Simulator,id=<udid>' \
  -only-testing:StillPointAppUITests/StillPointAppUITests/testIssue1201_sessionScreenTogglesHideRestoreAndPersistAcrossRelaunch \
  CODE_SIGNING_ALLOWED=NO
```

Each attaches a screenshot at every asserted state (`XCTAttachment`, kept always). `testIssue754_...` toggles the ambient-sound setting, which asks for the microphone; its interruption monitor taps Allow, or grant it first with `xcrun simctl privacy <udid> grant microphone com.brettonauerbach.stillpoint`.

## Fixture login account

Used when the auth screen is shown:

- Email: `ios.fixture@stillpoint.test`
- Password: `stillpoint-pass`

### Intention note failure

`SP_UI_TEST_INTENTION_NOTE_FAILURE=1` refuses note saves in the in-memory intention
API. `IntentionsUITests.swift` creates/selects a goal through the real native UI,
then verifies that a failed note remains editable and beginning without saving is
an explicit action. The fake is account-keyed and never contacts Telegram.

The fake signup creates a new identity and fresh account data. Buddy guest seats
are scoped to the user who sent the join, so a replacement account cannot read a
previous account's seat. These behaviors apply only in UI-test mode.

### Journal reflections

`SP_UI_TEST_JOURNAL_INSIGHTS=1` enables the in-memory reflections API with two
synthetic notes and a three-attempt quota. `SP_UI_TEST_JOURNAL_INSIGHTS_FAILURE=1`
returns a provider failure after counting the attempt. These never call a live
AI provider. The critical lane covers per-request consent, cited sources, closing
without saving results, and retained selection/fresh consent after failure.

### Encouragement clips

`SP_UI_TEST_ENCOURAGEMENT=1` enables the three-attempt preview fixture in UI test
mode. It returns a bundled MP3 without contacting a provider. Saved test clips
use a separate directory cleared by `SP_UI_TEST_RESET_STORE=1`. Relaunching with
both flags off keeps saved clips available and hides preview creation.
`SP_UI_TEST_ENCOURAGEMENT=retry` fails the first preview and the following
status request to exercise offline recovery and renewed consent.
