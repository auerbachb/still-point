import Foundation

// The fake buddy API for UI-test mode (issue #1204), split out of
// `UITestAPIStore.swift`. It models one waiting-room session the signed-in user can
// join, so a UI test can drive the invite flow without the network. The join
// outcome comes from `SP_UI_TEST_BUDDY_JOIN_OUTCOME` (`UITestBuddyJoinOutcome`).
// The state is in memory only: the app's pending-invite slot is too, so each launch
// starts from a session nobody has joined.

/// How the app learns how many joins the fake received, mirroring
/// `UITestSettingsRequests`. `RootView` shows the number on a UI-test-only marker.
public enum UITestBuddyJoinRequests {
    public static let didRecord = Notification.Name("StillPoint.UITest.buddyJoinRecorded")
    public static let countKey = "count"
    public static let finishedCountKey = "finishedCount"
}

/// The in-memory buddy session behind the fake.
struct UITestBuddyState: Sendable {
    static let sessionId = "00000000-0000-4000-8000-0000000000b1"
    static let hostUserId = "host-user"
    static let hostUsername = "ui_buddy_host"
    static let durationSeconds = 600

    struct Guest: Sendable {
        let userId: String
        var ready = false
        var joinedAt: String
        var leftAt: String?
    }

    /// Spent by the first join under `noNetworkOnce`.
    var isOnceSpent = false
    /// Joins received since launch, whatever their result.
    var joinAttempts = 0
    var finishedJoins = 0
    var revision = 1
    var isCancelled = false
    var guest: Guest?
}

extension UITestAPIStore {
    /// The error every buddy endpoint the fake does not model returns, so a UI-test
    /// launch never reaches the production server through one.
    static func unavailableBuddyEndpoint(_ name: String) -> APIError {
        APIError(status: 501, message: "\(name) is not available in the UI-test fake")
    }

    func joinBuddySession(token: String) async throws -> String {
        // Counted before the auth check, so a rejected join still shows in the count.
        buddy.joinAttempts += 1
        recordBuddyJoinAttempt()
        defer { buddy.finishedJoins += 1; recordBuddyJoinAttempt() }
        try ensureAuthenticated()
        let requestOwner = store.user.id
        if config.holdFirstBuddyJoinUntilLogout && buddy.joinAttempts == 1 {
            // Deliberately model a transport that completes after cancellation.
            // Logout releases it only after the app has cleared its identity.
            await withCheckedContinuation { heldBuddyJoin = $0 }
        }
        switch config.buddyJoinOutcome {
        case .success:
            break
        case .noNetwork:
            throw URLError(.notConnectedToInternet)
        case .noNetworkOnce:
            if !buddy.isOnceSpent {
                buddy.isOnceSpent = true
                throw URLError(.notConnectedToInternet)
            }
        case .invalid:
            throw Self.sessionNotFound
        case .expired:
            throw APIError(status: 409, message: "This session is no longer available")
        case .used:
            throw APIError(status: 409, message: "Session already started; new guests cannot join")
        case .notFriends:
            throw APIError(status: 403, message: "You must be friends with the host to join")
        }
        buddy.isCancelled = false
        // Joining again restores a guest who left, as the real route does.
        buddy.guest = UITestBuddyState.Guest(userId: requestOwner, joinedAt: Self.buddyTimestamp(), leftAt: nil)
        buddy.revision += 1
        return UITestBuddyState.sessionId
    }

    func getBuddySnapshot(sessionId: String) throws -> BuddySnapshotDTO {
        try ensureAuthenticated()
        let guest = try joinedGuest(sessionId: sessionId)
        let now = Self.buddyTimestamp()
        let me = store.user
        return BuddySnapshotDTO(
            id: UITestBuddyState.sessionId,
            state: "waiting",
            revision: buddy.revision,
            durationSeconds: UITestBuddyState.durationSeconds,
            startedAt: nil,
            serverNow: now,
            endsAt: nil,
            elapsedSeconds: nil,
            remainingSeconds: nil,
            // No room URL, so the app never asks for a meeting token.
            dailyRoomUrl: nil,
            hostUserId: UITestBuddyState.hostUserId,
            isHost: false,
            participants: [
                BuddyParticipantDTO(
                    userId: UITestBuddyState.hostUserId,
                    username: UITestBuddyState.hostUsername,
                    isHost: true,
                    ready: false,
                    joinedAt: now,
                    leftAt: nil,
                    connected: true,
                    participantCompletedAt: nil
                ),
                BuddyParticipantDTO(
                    userId: me.id,
                    username: me.username,
                    isHost: false,
                    ready: guest.ready,
                    joinedAt: guest.joinedAt,
                    leftAt: guest.leftAt,
                    connected: true,
                    participantCompletedAt: nil
                ),
            ]
        )
    }

    func setBuddyReady(sessionId: String, ready: Bool) throws {
        try ensureAuthenticated()
        _ = try joinedGuest(sessionId: sessionId)
        // The host is never ready, so the session stays in `waiting`.
        buddy.guest?.ready = ready
        buddy.revision += 1
    }

    func leaveBuddySession(sessionId: String) throws {
        try ensureAuthenticated()
        _ = try joinedGuest(sessionId: sessionId)
        buddy.guest?.leftAt = Self.buddyTimestamp()
        buddy.guest?.ready = false
        buddy.revision += 1
    }

    func cancelBuddySession(sessionId: String) throws {
        try ensureAuthenticated()
        guard sessionId == UITestBuddyState.sessionId else { throw Self.sessionNotFound }
        buddy.isCancelled = true
        buddy.revision += 1
    }

    /// The signed-in user's seat in the session, or the 404 the real route gives a
    /// stranger.
    private func joinedGuest(sessionId: String) throws -> UITestBuddyState.Guest {
        guard sessionId == UITestBuddyState.sessionId,
              !buddy.isCancelled,
              let guest = buddy.guest,
              guest.userId == store.user.id,
              guest.leftAt == nil else {
            throw Self.sessionNotFound
        }
        return guest
    }

    func releaseHeldBuddyJoin() {
        let pending = heldBuddyJoin
        heldBuddyJoin = nil
        pending?.resume()
    }

    private func recordBuddyJoinAttempt() {
        let count = buddy.joinAttempts
        let finished = buddy.finishedJoins
        Task { @MainActor in
            NotificationCenter.default.post(
                name: UITestBuddyJoinRequests.didRecord,
                object: nil,
                userInfo: [UITestBuddyJoinRequests.countKey: count, UITestBuddyJoinRequests.finishedCountKey: finished]
            )
        }
    }

    private static func buddyTimestamp() -> String {
        ISO8601DateFormatter().string(from: BusinessClock.now)
    }
}
