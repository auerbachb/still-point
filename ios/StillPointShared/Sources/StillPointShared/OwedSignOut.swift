import Foundation
import Security

/// #1250: signing out must not wait on the network, so the credentials that still
/// have to authenticate the two best-effort calls (unregister this device's push
/// token, end the server session) are captured *before* the local ones are
/// cleared, and used for those two requests only.
///
/// A captured session is never installed back into the shared token store, cookie
/// jar or `URLCredentialStorage`: the requests that carry it go through a
/// cookie-less session (see `APIClientSignOutTransport`), so a late response can
/// neither set a cookie nor read the credentials of whoever signed in since.
public struct CapturedSession: Codable, Equatable, Sendable {
    public let bearerToken: String?
    /// The `Cookie` header value for the API host, for a session carried by cookie
    /// alone (no bearer token).
    public let cookieHeader: String?

    public init(bearerToken: String?, cookieHeader: String?) {
        self.bearerToken = (bearerToken?.isEmpty == false) ? bearerToken : nil
        self.cookieHeader = (cookieHeader?.isEmpty == false) ? cookieHeader : nil
    }

    public static let empty = CapturedSession(bearerToken: nil, cookieHeader: nil)

    /// Nothing to authenticate with: there is no server call worth making.
    public var isEmpty: Bool { bearerToken == nil && cookieHeader == nil }
}

/// A device-token unregister that is still owed to the server after a sign-out.
///
/// Persisted so a failed attempt (offline, timeout, 5xx) is retried at the next
/// launch or foreground. The server scopes the removal to the account the captured
/// credentials belong to (`DELETE /api/device-token` matches on user and token), so
/// replaying it later can never unregister a token that another account has since
/// registered, and never touches that account's session.
public struct OwedSignOut: Codable, Equatable, Sendable {
    public let session: CapturedSession
    public let token: String
    public let apnsEnvironment: String

    public init(session: CapturedSession, token: String, apnsEnvironment: String) {
        self.session = session
        self.token = token
        self.apnsEnvironment = apnsEnvironment
    }
}

/// Where the one owed record lives between launches.
public protocol OwedSignOutStore: Sendable {
    func load() -> OwedSignOut?
    @discardableResult func save(_ owed: OwedSignOut) -> Bool
    func clear()
}

/// The two requests, sent with captured credentials.
public protocol SignOutTransport: Sendable {
    func unregisterDevice(_ owed: OwedSignOut) async throws
    func serverLogout(_ session: CapturedSession) async throws
}

/// Runs the best-effort remote half of a sign-out and retries what failed.
///
/// - One record is kept. A second sign-out replaces it: the device token belongs to
///   one account at a time on the server (registering it again moves it), so an
///   older account's unregister is moot once a newer account registered it.
/// - A record is cleared on success and on a permanent 4xx (the credentials are dead,
///   401, or the request can never succeed); it is kept on a network failure, 5xx,
///   408 or 429.
/// - Single flight: a retry that races a fresh sign-out re-runs once afterwards
///   instead of dropping the new record.
public actor SignOutCoordinator {
    private let store: OwedSignOutStore
    private let transport: SignOutTransport
    private var draining = false
    private var rerun = false
    /// Held only when the Keychain write failed, so the attempt that follows the
    /// sign-out still sends the unregister instead of finding nothing to send.
    private var unsavedOwed: OwedSignOut?

    public init(store: OwedSignOutStore, transport: SignOutTransport) {
        self.store = store
        self.transport = transport
    }

    /// Persists the unregister that is owed, before any network is attempted, so a
    /// kill between sign-out and the request still leaves it retryable. Nothing is
    /// owed when there is no credential to authenticate with.
    public func record(_ owed: OwedSignOut?) {
        guard let owed, !owed.session.isEmpty else { return }
        unsavedOwed = store.save(owed) ? nil : owed
    }

    /// A device token was just registered, by this account signing back in or any
    /// other. If a pending unregister is for that same token, drop it: replaying it
    /// later with the old credentials would remove the token the user just
    /// re-registered, and push would silently stop. The token is one row on the
    /// server, so the new registration already superseded the old one.
    public func supersede(token: String, apnsEnvironment: String) {
        if let owed = current(), owed.token == token, owed.apnsEnvironment == apnsEnvironment {
            discard(owed)
        }
    }

    private func current() -> OwedSignOut? { unsavedOwed ?? store.load() }

    private func discard(_ owed: OwedSignOut) {
        if current() == owed {
            unsavedOwed = nil
            store.clear()
        }
    }

    /// Sends what is owed, then the one-shot server logout for `endingSession` when
    /// given. The logout is not persisted: the server holds no session state for it
    /// (it only clears cookies, which the sign-out already removed locally).
    public func drain(endingSession: CapturedSession? = nil) async {
        if draining {
            rerun = true
            if let endingSession { await sendLogout(endingSession) }
            return
        }
        draining = true
        repeat {
            rerun = false
            if let owed = current() {
                do {
                    try await transport.unregisterDevice(owed)
                    discard(owed)
                } catch let error as APIError where Self.isPermanentFailure(error.status) {
                    discard(owed)
                } catch {
                    // Offline or 5xx: the record stays for the next launch/foreground.
                }
            }
        } while rerun
        // Released before the logout await: a drain arriving during it must run its
        // own loop, not set `rerun` for a loop that has already exited.
        draining = false
        if let endingSession { await sendLogout(endingSession) }
    }

    /// A 4xx means the credentials are dead or the request can never succeed, except
    /// 408 and 429, which are transient and worth retrying.
    private static func isPermanentFailure(_ status: Int) -> Bool {
        (400..<500).contains(status) && status != 408 && status != 429
    }

    private func sendLogout(_ session: CapturedSession) async {
        guard !session.isEmpty else { return }
        try? await transport.serverLogout(session)
    }
}

/// Keychain-backed store: the record holds a bearer token, so it never goes to
/// `UserDefaults`.
public struct KeychainOwedSignOutStore: OwedSignOutStore {
    private static let service = "still-point.owed-signout"
    private static let account = "sp-owed-signout"

    public init() {}

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
        ]
    }

    public func load() -> OwedSignOut? {
        var q = query
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        q[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(OwedSignOut.self, from: data)
    }

    @discardableResult
    public func save(_ owed: OwedSignOut) -> Bool {
        guard let data = try? JSONEncoder().encode(owed) else { return false }
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    public func clear() {
        SecItemDelete(query as CFDictionary)
    }
}
