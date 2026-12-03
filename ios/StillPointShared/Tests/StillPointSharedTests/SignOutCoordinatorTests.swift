import Foundation
import Testing
@testable import StillPointShared

/// #1250: the remote half of Log Out runs after the local sign-out, with captured
/// credentials, and a failed unregister is retried without ever touching another
/// account.
struct SignOutCoordinatorTests {
    final class MemoryStore: OwedSignOutStore, @unchecked Sendable {
        private let lock = NSLock()
        private var value: OwedSignOut?
        func load() -> OwedSignOut? { lock.lock(); defer { lock.unlock() }; return value }
        @discardableResult
        func save(_ owed: OwedSignOut) -> Bool { lock.lock(); defer { lock.unlock() }; value = owed; return true }
        func clear() { lock.lock(); defer { lock.unlock() }; value = nil }
    }

    /// A Keychain that refuses writes.
    final class FailingStore: OwedSignOutStore, @unchecked Sendable {
        func load() -> OwedSignOut? { nil }
        @discardableResult func save(_ owed: OwedSignOut) -> Bool { false }
        func clear() {}
    }

    final class FakeTransport: SignOutTransport, @unchecked Sendable {
        private let lock = NSLock()
        var unregisterResults: [Result<Void, Error>] = []
        var logoutResult: Result<Void, Error> = .success(())
        private var recordedUnregisters: [OwedSignOut] = []
        private var recordedLogouts: [CapturedSession] = []
        var onUnregister: (@Sendable () async -> Void)?
        var onLogout: (@Sendable () async -> Void)?

        var unregisters: [OwedSignOut] { lock.lock(); defer { lock.unlock() }; return recordedUnregisters }
        var logouts: [CapturedSession] { lock.lock(); defer { lock.unlock() }; return recordedLogouts }

        func unregisterDevice(_ owed: OwedSignOut) async throws {
            lock.lock()
            recordedUnregisters.append(owed)
            let result = unregisterResults.isEmpty ? .success(()) : unregisterResults.removeFirst()
            lock.unlock()
            await onUnregister?()
            try result.get()
        }

        func serverLogout(_ session: CapturedSession) async throws {
            lock.lock(); recordedLogouts.append(session); lock.unlock()
            await onLogout?()
            try logoutResult.get()
        }
    }

    actor Once {
        private var used = false
        func claim() -> Bool { defer { used = true }; return !used }
    }

    private let sessionA = CapturedSession(bearerToken: "token-A", cookieHeader: nil)
    private let sessionB = CapturedSession(bearerToken: "token-B", cookieHeader: nil)
    private func owed(_ session: CapturedSession, token: String = "dev-1") -> OwedSignOut {
        OwedSignOut(session: session, token: token, apnsEnvironment: "production")
    }
    private let offline = APIError(status: 0, message: "offline")

    @Test func testOnlineSendsUnregisterThenLogoutAndClearsTheRecord() async {
        let store = MemoryStore(), transport = FakeTransport()
        let coordinator = SignOutCoordinator(store: store, transport: transport)
        await coordinator.record(owed(sessionA))
        #expect(store.load() != nil)

        await coordinator.drain(endingSession: sessionA)

        #expect(transport.unregisters == [owed(sessionA)])
        #expect(transport.logouts == [sessionA])
        #expect(store.load() == nil)
    }

    @Test func testOfflineKeepsTheOwedRecordAndLaterRetrySendsIt() async {
        let store = MemoryStore(), transport = FakeTransport()
        transport.unregisterResults = [.failure(offline)]
        let coordinator = SignOutCoordinator(store: store, transport: transport)
        await coordinator.record(owed(sessionA))

        await coordinator.drain(endingSession: sessionA)
        #expect(store.load() == owed(sessionA))

        await coordinator.drain()
        #expect(transport.unregisters.count == 2)
        #expect(store.load() == nil)
    }

    @Test func testServerErrorIsRetriedButUnauthorizedClearsTheRecord() async {
        let store = MemoryStore(), transport = FakeTransport()
        transport.unregisterResults = [
            .failure(APIError(status: 503, message: "down")),
            .failure(APIError(status: 401, message: "expired")),
        ]
        let coordinator = SignOutCoordinator(store: store, transport: transport)
        await coordinator.record(owed(sessionA))

        await coordinator.drain()
        #expect(store.load() != nil)
        await coordinator.drain()
        #expect(store.load() == nil)
    }

    @Test func testTimeoutAndThrottleStatusesKeepTheRecord() async {
        let store = MemoryStore(), transport = FakeTransport()
        transport.unregisterResults = [
            .failure(APIError(status: 408, message: "timeout")),
            .failure(APIError(status: 429, message: "slow down")),
        ]
        let coordinator = SignOutCoordinator(store: store, transport: transport)
        await coordinator.record(owed(sessionA))

        await coordinator.drain()
        #expect(store.load() != nil)
        await coordinator.drain()
        #expect(store.load() != nil)
    }

    /// The retry uses the credentials captured at sign-out, whoever signed in since,
    /// and a new sign-out replaces the older record rather than mixing the two.
    @Test func testRetryNeverUsesAnotherAccountsCredentials() async {
        let store = MemoryStore(), transport = FakeTransport()
        transport.unregisterResults = [.failure(offline)]
        let coordinator = SignOutCoordinator(store: store, transport: transport)
        await coordinator.record(owed(sessionA))
        await coordinator.drain(endingSession: sessionA)

        await coordinator.record(owed(sessionB))
        await coordinator.drain(endingSession: sessionB)

        #expect(transport.unregisters.map(\.session) == [sessionA, sessionB])
        #expect(transport.logouts == [sessionA, sessionB])
        #expect(store.load() == nil)
    }

    @Test func testNothingIsOwedWithoutCredentials() async {
        let store = MemoryStore(), transport = FakeTransport()
        let coordinator = SignOutCoordinator(store: store, transport: transport)
        await coordinator.record(owed(.empty))
        await coordinator.record(nil)
        await coordinator.drain(endingSession: .empty)

        #expect(store.load() == nil)
        #expect(transport.unregisters.isEmpty)
        #expect(transport.logouts.isEmpty)
    }

    /// A sign-out that lands while a retry is in flight is sent too, and is not
    /// cleared by the older attempt finishing.
    @Test func testSignOutDuringARetryIsNotDropped() async {
        let store = MemoryStore(), transport = FakeTransport()
        let coordinator = SignOutCoordinator(store: store, transport: transport)
        await coordinator.record(owed(sessionA))
        let first = Once()
        let newer = owed(sessionB)
        let sessionBCopy = sessionB
        transport.onUnregister = {
            if await first.claim() {
                await coordinator.record(newer)
                await coordinator.drain(endingSession: sessionBCopy)
            }
        }

        await coordinator.drain()

        #expect(transport.unregisters.map(\.session) == [sessionA, sessionB])
        #expect(store.load() == nil)
        #expect(transport.logouts == [sessionB])
    }

    /// The same account signs back in and registers the same token while an offline
    /// sign-out's unregister is still owed: replaying it would remove that token.
    @Test func testReRegisteringTheSameTokenCancelsTheOwedUnregister() async {
        let store = MemoryStore(), transport = FakeTransport()
        transport.unregisterResults = [.failure(offline)]
        let coordinator = SignOutCoordinator(store: store, transport: transport)
        await coordinator.record(owed(sessionA, token: "dev-1"))
        await coordinator.drain(endingSession: sessionA)
        #expect(store.load() != nil)

        await coordinator.supersede(token: "dev-1", apnsEnvironment: "production")
        await coordinator.drain()

        #expect(store.load() == nil)
        #expect(transport.unregisters.count == 1)
    }

    @Test func testRegisteringADifferentTokenKeepsTheOwedUnregister() async {
        let store = MemoryStore(), transport = FakeTransport()
        transport.unregisterResults = [.failure(offline)]
        let coordinator = SignOutCoordinator(store: store, transport: transport)
        await coordinator.record(owed(sessionA, token: "dev-1"))
        await coordinator.drain(endingSession: sessionA)

        await coordinator.supersede(token: "dev-2", apnsEnvironment: "production")
        #expect(store.load() != nil)
    }

    /// A failed Keychain write must not turn into "nothing owed": the attempt right
    /// after the sign-out still sends the unregister.
    @Test func testKeychainWriteFailureStillSendsTheUnregister() async {
        let transport = FakeTransport()
        let coordinator = SignOutCoordinator(store: FailingStore(), transport: transport)
        await coordinator.record(owed(sessionA))
        await coordinator.drain(endingSession: sessionA)

        #expect(transport.unregisters == [owed(sessionA)])
    }

    /// A sign-out that arrives while the previous drain is awaiting its server
    /// logout still gets its unregister sent.
    @Test func testSignOutDuringTheLogoutAwaitIsNotDropped() async {
        let store = MemoryStore(), transport = FakeTransport()
        let coordinator = SignOutCoordinator(store: store, transport: transport)
        await coordinator.record(owed(sessionA))
        let first = Once()
        let newer = owed(sessionB)
        let sessionBCopy = sessionB
        transport.onLogout = {
            if await first.claim() {
                await coordinator.record(newer)
                await coordinator.drain(endingSession: sessionBCopy)
            }
        }

        await coordinator.drain(endingSession: sessionA)

        #expect(transport.unregisters.map(\.session) == [sessionA, sessionB])
        #expect(store.load() == nil)
    }

    @Test func testCapturedSessionDropsEmptyValues() {
        #expect(CapturedSession(bearerToken: "", cookieHeader: "").isEmpty)
        #expect(!CapturedSession(bearerToken: nil, cookieHeader: "a=b").isEmpty)
    }

    @Test func testSignOutRequestsCarryOnlyTheCapturedCredentials() {
        let base = URL(string: "https://example.test")!
        let transport = APIClientSignOutTransport(baseURLProvider: { base }, isUITest: false)
        let request = transport.makeRequest(
            method: "DELETE",
            path: "/api/device-token",
            session: CapturedSession(bearerToken: "token-A", cookieHeader: "sp_token=abc"),
            baseURL: base
        )
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token-A")
        #expect(request.value(forHTTPHeaderField: "Cookie") == "sp_token=abc")
        #expect(request.httpShouldHandleCookies == false)
        #expect(request.url?.absoluteString == "https://example.test/api/device-token")
    }

    @Test func testOwedRecordRoundTripsThroughCodable() throws {
        let value = owed(CapturedSession(bearerToken: "t", cookieHeader: "c=d"))
        let decoded = try JSONDecoder().decode(OwedSignOut.self, from: JSONEncoder().encode(value))
        #expect(decoded == value)
    }
}
