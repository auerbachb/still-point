import Foundation
import Testing
@testable import StillPointShared

/// #1204: the fake buddy API of `UITestAPIStore` and its join outcomes.
final class UITestAPIStoreBuddyTests {
    private let defaultsKey = "still-point.ui-test-store.buddy.tests.\(UUID().uuidString)"

    deinit {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }

    private func makeStore(outcome: String?, seedAuth: Bool = true) throws -> UITestAPIStore {
        var environment = [
            "SP_UI_TEST_MODE": "1",
            "SP_UI_TEST_SEED_AUTH": seedAuth ? "1" : "0",
            "SP_UI_TEST_RESET_STORE": "0",
        ]
        if let outcome {
            environment["SP_UI_TEST_BUDDY_JOIN_OUTCOME"] = outcome
        }
        return try #require(UITestAPIStore.make(environment: environment, defaultsKey: defaultsKey))
    }

    private func joinError(_ store: UITestAPIStore) async -> Error? {
        do {
            _ = try await store.joinBuddySession(token: "any-token")
            return nil
        } catch {
            return error
        }
    }

    @Test(arguments: [
        ("invalid", 404, "Session not found"),
        ("expired", 409, "This session is no longer available"),
        ("used", 409, "Session already started; new guests cannot join"),
        ("notFriends", 403, "You must be friends with the host to join"),
    ])
    func testAuthoritativeOutcomesMatchTheServerContract(outcome: String, status: Int, message: String) async throws {
        let store = try makeStore(outcome: outcome)
        let error = try #require(await joinError(store))
        let apiError = try #require(error as? APIError)
        #expect(apiError.status == status)
        #expect(apiError.message == message)
        #expect(BuddyInviteJoinFailure.classify(error) == .authoritative)
    }

    @Test func testNoNetworkIsTransientOnEveryAttempt() async throws {
        let store = try makeStore(outcome: "noNetwork")
        for _ in 0..<3 {
            let error = try #require(await joinError(store))
            #expect(BuddyInviteJoinFailure.classify(error) == .transient)
        }
    }

    @Test func testNoNetworkOnceFailsOnceThenSucceeds() async throws {
        let store = try makeStore(outcome: "noNetworkOnce")
        let first = try #require(await joinError(store))
        #expect(BuddyInviteJoinFailure.classify(first) == .transient)
        let sessionId = try await store.joinBuddySession(token: "any-token")
        #expect(sessionId == UITestBuddyState.sessionId)
    }

    @Test func testUnknownOutcomeFallsBackToSuccess() async throws {
        #expect(UITestBuddyJoinOutcome.parse("bogus") == .success)
        #expect(UITestBuddyJoinOutcome.parse(nil) == .success)
        #expect(UITestBuddyJoinOutcome.parse("NotFriends") == .notFriends)
    }

    @Test func testSuccessSnapshotWaitsWithTheUserAsAParticipant() async throws {
        let store = try makeStore(outcome: nil)
        let sessionId = try await store.joinBuddySession(token: "any-token")
        let snapshot = try await store.getBuddySnapshot(sessionId: sessionId)
        #expect(snapshot.id == sessionId)
        #expect(snapshot.state == "waiting")
        #expect(snapshot.dailyRoomUrl == nil)
        let me = snapshot.participants.first { !$0.isHost }
        #expect(me?.leftAt == nil)
        #expect(me?.ready == false)
        #expect(snapshot.participants.contains { $0.isHost })
    }

    @Test func testReadyAndLeaveChangeTheSnapshot() async throws {
        let store = try makeStore(outcome: nil)
        let sessionId = try await store.joinBuddySession(token: "any-token")
        let joined = try await store.getBuddySnapshot(sessionId: sessionId)

        try await store.setBuddyReady(sessionId: sessionId, ready: true)
        let ready = try await store.getBuddySnapshot(sessionId: sessionId)
        #expect(ready.participants.first { !$0.isHost }?.ready == true)
        #expect(ready.state == "waiting")
        #expect(ready.revision > joined.revision)

        try await store.leaveBuddySession(sessionId: sessionId)
        let error = await snapshotError(store, sessionId: sessionId)
        #expect((error as? APIError)?.status == 404)
    }

    @Test func testSnapshotBeforeJoiningIsNotFound() async throws {
        let store = try makeStore(outcome: nil)
        let error = await snapshotError(store, sessionId: UITestBuddyState.sessionId)
        #expect((error as? APIError)?.status == 404)
    }

    @Test func testSignedOutJoinIsRejected() async throws {
        let store = try makeStore(outcome: nil, seedAuth: false)
        let error = try #require(await joinError(store))
        #expect((error as? APIError)?.status == 401)
    }

    @Test func testNewSignupCannotReadThePreviousAccountsGuestSeat() async throws {
        let store = try makeStore(outcome: nil)
        let first = try #require(try await store.me())
        let sessionId = try await store.joinBuddySession(token: "first-account-invite")
        _ = await store.logout()
        let second = await store.signup(email: "other@example.test", username: "other_account", password: "other-password")
        #expect(second.id != first.id)
        #expect(second.username == "other_account")
        #expect((await snapshotError(store, sessionId: sessionId) as? APIError)?.status == 404)
    }

    private func snapshotError(_ store: UITestAPIStore, sessionId: String) async -> Error? {
        do {
            _ = try await store.getBuddySnapshot(sessionId: sessionId)
            return nil
        } catch {
            return error
        }
    }
}
