import Foundation

// Launch config for `UITestAPIStore`, read from the `SP_UI_TEST_*` environment.
// Split out of `UITestAPIStore.swift` (issue #1052) so new launch flags land here
// instead of in the fake backend's request handlers.

/// How `SP_UI_TEST_FORCE_SESSIONS_FAILURE` fails the sessions endpoints (#957).
enum UITestSessionsFailureMode: Equatable, Sendable {
    /// No forced failure.
    case none
    /// `getSessions` and `getTracksDoneToday` fail with a 503 on every call
    /// (`1`, `true`, `yes`, `on`).
    case always
    /// Only the first `getSessions` call in the process fails with a 503, and
    /// `getTracksDoneToday` never fails (`once`). Lets a UI test tap History's Retry
    /// and see the next load succeed.
    case once

    /// Reads the variable's value. Case-insensitive and not trimmed, like the other
    /// `SP_UI_TEST_*` flags. Any other value, or no value, is `none`.
    static func parse(_ value: String?) -> UITestSessionsFailureMode {
        guard let value else { return .none }
        if value.lowercased() == "once" { return .once }
        return UITestConfig.truthy(value) ? .always : .none
    }
}

/// Which dual-track state the seeded account starts in (#1199). Read from
/// `SP_UI_TEST_DUAL_TRACK` and `SP_UI_TEST_DUAL_TRACK_PRIMARY_DONE`.
enum UITestDualTrackSeed: Equatable, Sendable {
    /// No dual-track seed: the fixture account stays single-track.
    case none
    /// Dual-track on with no sit yet today, so both tracks are due.
    case bothDue
    /// Dual-track on with a completed Track One sit today, so only Track Two is due.
    case primaryDone
}

/// How `SP_UI_TEST_BUDDY_JOIN_OUTCOME` answers a buddy join (#1204). The failures
/// mirror what `src/app/api/buddy/sessions/join/route.ts` returns.
enum UITestBuddyJoinOutcome: Equatable, Sendable {
    /// The join succeeds (the default).
    case success
    /// Every join fails as a dead network does.
    case noNetwork
    /// The first join fails as a dead network does; later ones succeed.
    case noNetworkOnce
    /// No such invite: 404.
    case invalid
    /// The session is over: 409.
    case expired
    /// The session already started and takes no new guests: 409.
    case used
    /// The joiner is not friends with the host: 403.
    case notFriends

    /// Case-insensitive. An unknown or missing value is `success`.
    static func parse(_ value: String?) -> UITestBuddyJoinOutcome {
        switch value?.lowercased() {
        case "nonetwork": return .noNetwork
        case "nonetworkonce": return .noNetworkOnce
        case "invalid": return .invalid
        case "expired": return .expired
        case "used": return .used
        case "notfriends": return .notFriends
        default: return .success
        }
    }
}

struct UITestConfig: Sendable {
    let seedAuthenticated: Bool
    let resetStore: Bool
    let forceLaunchOffline: Bool
    let forceTokenExpired: Bool
    let sessionsFailureMode: UITestSessionsFailureMode
    /// #875: every `createSession` fails as a dead network does
    /// (`SP_UI_TEST_FORCE_CREATE_SESSION_FAILURE`), so a completed sit stays
    /// pending sync.
    let forceCreateSessionFailure: Bool
    let forceUsernameConflict: Bool
    /// Deterministic marketing/scenario data for Fastlane snapshot runs (Issue #325).
    let snapshotSeed: Bool
    /// #887: how long the held `me()` read waits, in seconds
    /// (`SP_UI_TEST_HOLD_ME_SECONDS`). `nil` when no read is held.
    let holdMeSeconds: Double?
    /// #887: the held `me()` read answers as the second account
    /// (`SP_UI_TEST_SECOND_ACCOUNT`).
    let secondAccount: Bool
    /// #1199: the dual-track account state the seeded store starts in.
    let dualTrackSeed: UITestDualTrackSeed
    /// #1199: an active miss-a-day recovery ramp on the primary track
    /// (`SP_UI_TEST_RECOVERY_RAMP`).
    let recoveryRampSeed: Bool
    /// #1199: web-logged focus sessions, with and without a category
    /// (`SP_UI_TEST_FOCUS_HISTORY`).
    let focusHistorySeed: Bool

    /// #1204: a single-track account with a completed sit yesterday and the day
    /// before (`SP_UI_TEST_YESTERDAY_DONE`). Dated from the business clock, so a
    /// test pairs it with `SP_UI_TEST_NOW` to open just after midnight or at 6:00.
    let yesterdayDoneSeed: Bool
    /// #1204: how the fake buddy API answers a join (`SP_UI_TEST_BUDDY_JOIN_OUTCOME`).
    let buddyJoinOutcome: UITestBuddyJoinOutcome
    /// #785: keep the first fake join in flight until logout, ignoring task cancellation.
    let holdFirstBuddyJoinUntilLogout: Bool
    /// #1204: an invite link the app receives once at launch, through the same
    /// path as a tapped link (`SP_UI_TEST_BUDDY_INVITE_URL`).
    let buddyInviteURL: String?
    /// #1204: the instant the business clock starts at (`SP_UI_TEST_NOW`).
    let fixedNow: Date?
    /// #1204: the zone local days are read in (`SP_UI_TEST_TIME_ZONE`).
    let timeZone: TimeZone?

    /// True when any #1199 state seed is set, so the store is built from the seed.
    var hasStateSeed: Bool {
        dualTrackSeed != .none || recoveryRampSeed || focusHistorySeed || yesterdayDoneSeed
    }

    /// #896: a signed-in config with every forced failure off, for the package's
    /// unit tests of the fake server's rules.
    static let unitTest = UITestConfig(
        seedAuthenticated: true,
        resetStore: false,
        forceLaunchOffline: false,
        forceTokenExpired: false,
        sessionsFailureMode: .none,
        forceCreateSessionFailure: false,
        forceUsernameConflict: false,
        snapshotSeed: false,
        holdMeSeconds: nil,
        secondAccount: false,
        dualTrackSeed: .none,
        recoveryRampSeed: false,
        focusHistorySeed: false,
        yesterdayDoneSeed: false,
        buddyJoinOutcome: .success,
        holdFirstBuddyJoinUntilLogout: false,
        buddyInviteURL: nil,
        fixedNow: nil,
        timeZone: nil
    )

    static func from(environment env: [String: String]) -> UITestConfig? {
        guard truthy(env["SP_UI_TEST_MODE"]) else { return nil }
        let timeZone = env["SP_UI_TEST_TIME_ZONE"].flatMap { TimeZone(identifier: $0) }
        return UITestConfig(
            seedAuthenticated: truthy(env["SP_UI_TEST_SEED_AUTH"]),
            resetStore: truthy(env["SP_UI_TEST_RESET_STORE"]),
            forceLaunchOffline: truthy(env["SP_UI_TEST_FORCE_LAUNCH_OFFLINE"]),
            forceTokenExpired: truthy(env["SP_UI_TEST_FORCE_TOKEN_EXPIRED"]),
            sessionsFailureMode: UITestSessionsFailureMode.parse(env["SP_UI_TEST_FORCE_SESSIONS_FAILURE"]),
            forceCreateSessionFailure: truthy(env["SP_UI_TEST_FORCE_CREATE_SESSION_FAILURE"]),
            forceUsernameConflict: truthy(env["SP_UI_TEST_FORCE_USERNAME_CONFLICT"]),
            snapshotSeed: truthy(env["SP_UI_TEST_SNAPSHOT_SEED"]),
            holdMeSeconds: env["SP_UI_TEST_HOLD_ME_SECONDS"].flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil },
            secondAccount: truthy(env["SP_UI_TEST_SECOND_ACCOUNT"]),
            dualTrackSeed: truthy(env["SP_UI_TEST_DUAL_TRACK_PRIMARY_DONE"]) ? .primaryDone
                : truthy(env["SP_UI_TEST_DUAL_TRACK"]) ? .bothDue : .none,
            recoveryRampSeed: truthy(env["SP_UI_TEST_RECOVERY_RAMP"]),
            focusHistorySeed: truthy(env["SP_UI_TEST_FOCUS_HISTORY"]),
            yesterdayDoneSeed: truthy(env["SP_UI_TEST_YESTERDAY_DONE"]),
            buddyJoinOutcome: UITestBuddyJoinOutcome.parse(env["SP_UI_TEST_BUDDY_JOIN_OUTCOME"]),
            holdFirstBuddyJoinUntilLogout: truthy(env["SP_UI_TEST_BUDDY_HOLD_UNTIL_LOGOUT"]),
            buddyInviteURL: env["SP_UI_TEST_BUDDY_INVITE_URL"].flatMap { $0.isEmpty ? nil : $0 },
            fixedNow: env["SP_UI_TEST_NOW"].flatMap { BusinessClock.parseInstant($0, timeZone: timeZone) },
            timeZone: timeZone
        )
    }

    /// The values every boolean `SP_UI_TEST_*` flag accepts, case-insensitively.
    private static let truthyValues: Set<String> = ["1", "true", "yes", "on"]

    fileprivate static func truthy(_ value: String?) -> Bool {
        guard let value else { return false }
        return truthyValues.contains(value.lowercased())
    }
}
