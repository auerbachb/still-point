import Foundation
import os

/// Network client for the Still Point web API.
/// Uses cookie auth where available and bearer token auth for native reliability.
public actor APIClient {
    public static let shared = APIClient()

    /// Diagnostic logger. Used for the `[E2E-DIAG]` lines so they reach the
    /// xcresult log (`print()` from the app process is not captured).
    /// Subsystem matches the bundle id; category lets us filter in Console.
    nonisolated static let diagLog = Logger(subsystem: "com.brettonauerbach.stillpoint", category: "e2e-diag")

    /// The deployed web app. Every build configuration targets it; local dev
    /// overrides it at runtime with `setBaseURL(_:)`.
    private static let defaultBaseURL = URL(string: "https://still-point.me")!

    private var baseURL: URL

    private let session: URLSession

    /// The single UI-test seam. Non-nil only when the app launches in UI-test
    /// mode (`SP_UI_TEST_MODE`); every request checks this and delegates to the
    /// fake backend instead of hitting the network (issue #416).
    private let uiTestAPIStore: UITestAPIStore?

    private init() {
        self.baseURL = Self.defaultBaseURL

        let config = URLSessionConfiguration.default
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.httpCookieStorage = .shared
        self.session = URLSession(configuration: config)

        let store = UITestAPIStore.fromProcessInfo()
        self.uiTestAPIStore = store

        // The UI-test store owns wiping the UITest/AudioEngine defaults on a
        // reset launch, but the session artifacts (auth token, cookies, URL
        // credentials) live here on the client — so clear them too when a
        // reset was requested. See issue #266 for why a full wipe is needed.
        if let store, store.resetStore {
            Self.clearPersistedSessionArtifacts(session: session)
        }
    }

    /// Static analog of `clearLocalSessionArtifacts()` for use during init,
    /// when the actor's instance methods are not yet available.
    private static func clearPersistedSessionArtifacts(session: URLSession) {
        // #1058: the credentials are going, so their owner is unknown from here
        // until the next sign-in publishes one.
        CredentialOwner.shared.invalidate()
        _ = AuthTokenStore.clear()
        // #665: the offline identity cache is a session artifact too. Clearing it
        // here covers every authoritative teardown at once — sign-out (including a
        // sign-out performed while offline, since `logout()` clears in a `defer`),
        // account deletion, and a UI-test reset launch — so no path can leave a
        // cached identity behind for the next launch to resurrect.
        CachedIdentityStore.clear()

        let cookieStorage = session.configuration.httpCookieStorage ?? .shared
        for cookie in cookieStorage.cookies ?? [] {
            cookieStorage.deleteCookie(cookie)
        }

        let credentialStorage = URLCredentialStorage.shared
        for (protectionSpace, credentialsByUser) in credentialStorage.allCredentials {
            for credential in credentialsByUser.values {
                credentialStorage.remove(credential, for: protectionSpace)
            }
        }
    }

    public func setBaseURL(_ url: URL) {
        self.baseURL = url
    }

    // MARK: - Auth

    public func signup(email: String, username: String, password: String) async throws -> UserDTO {
        if let uiTestAPIStore {
            return await uiTestAPIStore.signup(email: email, username: username, password: password)
        }
        let body: [String: String] = ["email": email, "username": username, "password": password]
        return try await signIn { try await self.post("/api/auth/signup", body: body) }
    }

    public func login(email: String, password: String) async throws -> UserDTO {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.login(email: email, password: password)
        }
        // Web app sends username too but only uses email+password for login
        let body: [String: String] = ["email": email, "username": "", "password": password]
        return try await signIn { try await self.post("/api/auth/login", body: body) }
    }

    /// Native Sign in with Apple → server verifies JWT and returns `user` + `token` (same as login with ios header).
    public func signInWithApple(_ request: AppleNativeSignInRequest) async throws -> UserDTO {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.signInWithApple()
        }
        return try await signIn { try await self.post("/api/auth/apple-native", body: request) }
    }

    /// Native Sign in with Google → server verifies the Google ID token and returns `user` + `token` (same as login with ios header).
    public func signInWithGoogle(_ request: GoogleNativeSignInRequest) async throws -> UserDTO {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.signInWithGoogle()
        }
        return try await signIn { try await self.post("/api/auth/google-native", body: request) }
    }

    /// Sends a sign-in request and installs the credentials it returns (#1058).
    ///
    /// The owner is invalidated *before* the request leaves, not only once the
    /// response is in: a successful response sets the shared session cookie as it
    /// arrives, and for an account signed in by cookie alone that cookie is the
    /// credential. Invalidating first means no session-hold report built while the
    /// sign-in is in flight can be sent for the outgoing account under the incoming
    /// account's cookie.
    ///
    /// A request the server rejected (4xx) set no cookie, so the outgoing account
    /// still owns the credentials and is restored, unless the owner changed since.
    /// Any other failure leaves the owner unknown until `/me` confirms it.
    private func signIn(_ send: () async throws -> UserResponse) async throws -> UserDTO {
        let outgoing = CredentialOwner.shared.snapshot
        let invalidated = CredentialOwner.shared.invalidate()
        let response: UserResponse
        do {
            response = try await send()
        } catch let error as APIError where (400..<500).contains(error.status) {
            if let outgoingAccountId = outgoing.accountId {
                CredentialOwner.shared.confirm(accountId: outgoingAccountId, ifStillCurrent: invalidated)
            }
            throw error
        }
        return try installCredentials(from: response)
    }

    /// Installs the credentials a sign-in response carries and publishes their owner
    /// (#1058). The owner is invalidated first, so no reader pairs the outgoing
    /// account with the incoming token, and published only once the credentials are
    /// in place. A failed save leaves the owner unknown, so nothing reports a session
    /// hold until `/me` confirms who the device is signed in as.
    private func installCredentials(from response: UserResponse) throws -> UserDTO {
        CredentialOwner.shared.invalidate()
        if let token = response.token, !token.isEmpty {
            guard AuthTokenStore.save(token) else {
                throw APIError(status: 0, message: "Unable to securely save auth token")
            }
        } else {
            // No bearer token: the session cookie this response set is the
            // credential, and it belongs to the same user.
            _ = AuthTokenStore.clear()
        }
        CredentialOwner.shared.publish(accountId: response.user.id)
        return response.user
    }

    public func requestPasswordReset(email: String) async throws -> String {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.requestPasswordReset(email: email)
        }
        let body: [String: String] = ["email": email]
        let response: PasswordResetRequestResponse = try await post("/api/auth/password-reset/request", body: body)
        return response.message
    }

    public func logout() async throws {
        if let uiTestAPIStore {
            if await uiTestAPIStore.logout() {
                clearLocalSessionArtifacts()
            }
            return
        }
        defer { clearLocalSessionArtifacts() }
        let _: [String: Bool] = try await post("/api/auth/logout", body: Optional<String>.none)
    }

    /// #1250: ends the session on this device without touching the network.
    ///
    /// Captures the credentials that are about to go (bearer token and the API
    /// host's cookies), then clears every local session artifact in one actor step
    /// with no suspension between, so the credentials returned are the signing-out
    /// account's even if someone signs in the instant after. Send the remote half
    /// with `signOutTransport()`.
    public func endSessionLocally() async -> CapturedSession {
        let captured = capturedSession()
        clearLocalSessionArtifacts()
        if let uiTestAPIStore {
            _ = await uiTestAPIStore.logout()
            return .empty
        }
        return captured
    }

    /// The transport for `SignOutCoordinator`. Requests carry only the captured
    /// credentials, over a session with no cookie handling, so they neither read nor
    /// write the shared jar or token store.
    public func signOutTransport() -> SignOutTransport {
        APIClientSignOutTransport(
            baseURLProvider: { [weak self] in await self?.currentBaseURL() ?? Self.defaultBaseURL },
            isUITest: uiTestAPIStore != nil
        )
    }

    /// Read at send time, so a runtime `setBaseURL(_:)` (local dev) is honored.
    func currentBaseURL() -> URL { baseURL }

    private func capturedSession() -> CapturedSession {
        let storage = session.configuration.httpCookieStorage ?? .shared
        var cookieHeader: String?
        if let cookies = storage.cookies(for: baseURL), !cookies.isEmpty {
            cookieHeader = HTTPCookie.requestHeaderFields(with: cookies)["Cookie"]
        }
        return CapturedSession(bearerToken: AuthTokenStore.load(), cookieHeader: cookieHeader)
    }

    public func deleteAccount(ownerId: String) async throws {
        if let uiTestAPIStore {
            if await uiTestAPIStore.deleteAccount() {
                clearLocalSessionArtifacts()
            }
            return
        }
        _ = try await accountTransport(method: "DELETE", path: "/api/account", body: nil, ownerId: ownerId)
        clearLocalSessionArtifacts()
    }

    /// UI-test mode only (#887); a no-op otherwise. `RootView` calls this when the
    /// scene goes to the background, which arms the held `me()` read a UI test asks
    /// for with `SP_UI_TEST_HOLD_ME_SECONDS`. See `UITestAPIStore.armHeldMeRead()`.
    public func uiTestSceneDidEnterBackground() async {
        await uiTestAPIStore?.armHeldMeRead()
    }

    public func me(today: String? = nil) async throws -> UserDTO? {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.me(today: today)
        }
        let path: String
        if let today, !today.isEmpty, SessionCalendar.isValidSessionCalendarDate(today) {
            path = "/api/auth/me?date=\(queryEncoded(today))"
        } else {
            path = "/api/auth/me"
        }
        // #1058: `/me` names the account behind the credentials already installed,
        // which is how the owner becomes known after a cold start. Taken before the
        // request so a sign-in that lands while it is in flight is not overwritten.
        let ownerBeforeRequest = CredentialOwner.shared.snapshot
        do {
            let response: UserResponse = try await get(path)
            CredentialOwner.shared.confirm(accountId: response.user.id, ifStillCurrent: ownerBeforeRequest)
            return response.user
        } catch let error as APIError where error.status == 401 && error.code != "TOKEN_EXPIRED" {
            return nil
        }
    }

    // MARK: - Device Tokens

    public func registerDeviceToken(_ request: DeviceTokenRegistrationRequest) async throws -> DeviceTokenResponse.RegisteredDeviceToken {
        if let uiTestAPIStore {
            return await uiTestAPIStore.registerDeviceToken(request)
        }
        let response: DeviceTokenResponse = try await post("/api/device-token", body: request)
        return response.deviceToken
    }

    public func unregisterDeviceToken(_ request: DeviceTokenRegistrationRequest) async throws {
        if uiTestAPIStore != nil {
            return
        }
        try await delete("/api/device-token", body: request)
    }

    // MARK: - Sessions

    public func getSessions(today: String? = nil) async throws -> (sessions: [SessionDTO], stats: StatsDTO) {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.getSessions(today: today)
        }
        let path: String
        if let today, !today.isEmpty {
            path = "/api/sessions?today=\(queryEncoded(today))"
        } else {
            path = "/api/sessions"
        }
        let response: SessionsResponse = try await get(path)
        return (response.sessions, response.stats)
    }

    public func getTracksDoneToday(date: String) async throws -> TracksDoneTodayDTO {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.getTracksDoneToday(date: date)
        }
        let response: TracksDoneTodayResponse = try await get("/api/track/done-today?date=\(queryEncoded(date))")
        return response.tracksDoneToday
    }

    public func createSession(_ data: CreateSessionRequest) async throws -> SessionDTO {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.createSession(data)
        }
        let response: SessionResponse = try await post("/api/sessions", body: data)
        return response.session
    }

    public func getSessionBySessionId(_ sessionId: String) async throws -> (session: SessionDTO, thoughts: [ThoughtDTO]) {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.getSession(sessionId: sessionId)
        }
        let response: SessionDetailResponse = try await get("/api/sessions/by-session/\(sessionId)")
        return (response.session, response.thoughts)
    }

    /// #635: before/after mood matrix via PATCH /api/sessions/by-session/{sessionId}.
    public func updateSessionMoodMatrix(sessionId: String, patch moodPatch: MoodMatrixPatch) async throws -> SessionDTO {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.updateSessionMoodMatrix(sessionId: sessionId, patch: moodPatch)
        }
        let response: SessionResponse = try await patch("/api/sessions/by-session/\(sessionId)", body: moodPatch)
        return response.session
    }

    // MARK: - Thoughts

    public func getThoughts() async throws -> [ThoughtDTO] {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.getThoughts()
        }
        let response: ThoughtsResponse = try await get("/api/thoughts")
        return response.thoughts
    }

    public func batchThoughts(_ data: BatchThoughtsRequest) async throws -> [ThoughtDTO] {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.batchThoughts(data)
        }
        let response: ThoughtsResponse = try await post("/api/thoughts/batch", body: data)
        return response.thoughts
    }

    // MARK: - Board

    public func getBoard() async throws -> [BoardEntryDTO] {
        if let uiTestAPIStore {
            return await uiTestAPIStore.getBoard()
        }
        let response: BoardResponse = try await get("/api/board")
        return response.board
    }

    // MARK: - Settings

    public func updateSettings(isPublic: Bool) async throws -> UserDTO {
        try await updateSettings(body: SettingsPatchBody(isPublic: isPublic))
    }

    public func updateSettings(username: String) async throws -> UserDTO {
        try await updateSettings(body: SettingsPatchBody(username: username))
    }

    /// #88: opt-in pre-session aphorism toggle.
    public func updateSettings(aphorismsEnabled: Bool) async throws -> UserDTO {
        try await updateSettings(body: SettingsPatchBody(aphorismsEnabled: aphorismsEnabled))
    }

    /// #113: opt-in ARKit gaze attention tracking during sessions.
    public func updateSettings(attentionTrackingEnabled: Bool) async throws -> UserDTO {
        try await updateSettings(body: SettingsPatchBody(attentionTrackingEnabled: attentionTrackingEnabled))
    }

    /// #563: opt-in ambient sound level capture during solo sits.
    public func updateSettings(ambientSoundEnabled: Bool) async throws -> UserDTO {
        try await updateSettings(body: SettingsPatchBody(ambientSoundEnabled: ambientSoundEnabled))
    }

    /// #708: whether the long (primary) session is the morning or evening sit.
    public func updateSettings(longSessionPeriod: SessionPeriod) async throws -> UserDTO {
        try await updateSettings(body: SettingsPatchBody(longSessionPeriod: longSessionPeriod))
    }

    private func updateSettings(body: SettingsPatchBody) async throws -> UserDTO {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.updateSettings(
                isPublic: body.isPublic,
                username: body.username,
                aphorismsEnabled: body.aphorismsEnabled,
                attentionTrackingEnabled: body.attentionTrackingEnabled,
                ambientSoundEnabled: body.ambientSoundEnabled,
                longSessionPeriod: body.longSessionPeriod
            )
        }
        let response: UserResponse = try await patch("/api/settings", body: body)
        return response.user
    }

    /// #240: opt into the dual-track fork (enable a second daily track).
    public func enableDualTrack() async throws -> UserDTO {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.enableDualTrack()
        }
        let response: UserResponse = try await post("/api/track", body: Optional<String>.none)
        return response.user
    }

    // MARK: - Notification preferences

    public func getNotificationPreferences() async throws -> NotificationPreferencesDTO {
        if let uiTestAPIStore {
            return await uiTestAPIStore.getNotificationPreferences()
        }
        let response: NotificationPreferencesResponse = try await get("/api/notifications/preferences")
        return response.preferences
    }

    public func updateNotificationPreferences(_ preferencesPatch: NotificationPreferencesPatch) async throws -> NotificationPreferencesDTO {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.updateNotificationPreferences(preferencesPatch)
        }
        let response: NotificationPreferencesResponse = try await patch(
            "/api/notifications/preferences",
            body: preferencesPatch
        )
        return response.preferences
    }

    /// Reports whether a sit is running so the server withholds Still Point's own
    /// pushes for the duration (#709). The server stores a short TTL, so callers
    /// refresh this while the sit runs and clear it when the sit ends.
    ///
    /// - Parameter expectedOwnerAccountId: the account the hold belongs to (#1058).
    ///   The report is skipped, silently, unless that account owns the credentials
    ///   the request is built with: a hold queued for one account must never be
    ///   sent under another's, which would silence the wrong account's pushes.
    public func reportSessionNotificationState(
        active: Bool,
        sessionKey: String? = nil,
        expectedOwnerAccountId: String
    ) async throws {
        if uiTestAPIStore != nil {
            return
        }
        let owner = CredentialOwner.shared.snapshot
        guard owner.accountId == expectedOwnerAccountId else { return }
        var request = makeRequest(method: "POST", path: "/api/notifications/session-state")
        // `makeRequest` loaded the token; skip if the owner changed while it did.
        guard CredentialOwner.shared.isCurrent(owner) else { return }
        request.httpBody = try JSONEncoder().encode(
            SessionNotificationStateRequest(active: active, sessionKey: sessionKey)
        )
        _ = try await executeRaw(request)
    }

    // MARK: - Personal intentions (#1219)

    public func getIntentions(ownerId: String) async throws -> IntentionStateDTO {
        try await accountRequest(method: "GET", path: "/api/intentions", ownerId: ownerId)
    }

    public func getActiveIntention(ownerId: String) async throws -> ActiveIntentionDTO {
        try await accountRequest(method: "GET", path: "/api/intentions/active", ownerId: ownerId)
    }

    public func saveIntention(id: String?, value: IntentionWrite, ownerId: String) async throws {
        let path = try intentionPath(id)
        let _: IntentionWriteResponse = try await accountRequest(method: id == nil ? "POST" : "PATCH", path: path, body: JSONEncoder().encode(value), ownerId: ownerId)
    }

    public func archiveIntention(id: String, archived: Bool, ownerId: String) async throws {
        let _: IntentionWriteResponse = try await accountRequest(method: "PATCH", path: intentionPath(id), body: JSONEncoder().encode(["archived": archived]), ownerId: ownerId)
    }

    public func saveIntentionPreferences(_ prefs: IntentionPreferencesDTO, ownerId: String) async throws {
        let _: IntentionPreferencesResponse = try await accountRequest(method: "PUT", path: "/api/intentions/preferences", body: JSONEncoder().encode(prefs), ownerId: ownerId)
    }

    public func saveIntentionNote(intentionId: String, body: String, ownerId: String) async throws {
        let _: IntentionNoteResponse = try await accountRequest(method: "POST", path: intentionPath(intentionId) + "/notes", body: JSONEncoder().encode(["body": body]), ownerId: ownerId)
    }

    public func connectIntentionTelegram(ownerId: String) async throws -> TelegramIntentionLink {
        try await accountRequest(method: "POST", path: "/api/intentions/telegram", ownerId: ownerId)
    }

    public func disconnectIntentionTelegram(ownerId: String) async throws {
        let _: IntentionDisconnectResponse = try await accountRequest(method: "DELETE", path: "/api/intentions/telegram", ownerId: ownerId)
    }

    private func intentionPath(_ id: String?) throws -> String {
        guard let id else { return "/api/intentions" }
        guard UUID(uuidString: id) != nil else { throw APIError(status: 400, message: "Invalid intention") }
        return "/api/intentions/\(id)"
    }

    /// Guard both request construction and response delivery against a shared
    /// credential change, including a scene whose currentUser has not caught up.
    private func accountRequest<T: Decodable>(method: String, path: String, body: Data? = nil, ownerId: String) async throws -> T {
        try Task.checkCancellation()
        if let uiTestAPIStore {
            let data: Data
            if path.hasPrefix("/api/intentions") {
                data = try await uiTestAPIStore.intentionRequest(method: method, path: path, body: body, ownerId: ownerId)
            } else {
                data = try await uiTestAPIStore.journalRequest(method: method, path: path, body: body, ownerId: ownerId)
            }
            return try JSONDecoder().decode(T.self, from: data)
        }
        let (data, _) = try await accountTransport(method: method, path: path, body: body, ownerId: ownerId)
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// JSON reads and binary previews use identical credential-generation checks.
    private func accountTransport(
        method: String, path: String, body: Data?, ownerId: String
    ) async throws -> (Data, HTTPURLResponse) {
        guard uiTestAPIStore == nil else { throw CancellationError() }
        try Task.checkCancellation()
        // Verify an unknown owner without /me's practice-day side effects:
        // a stale scene cannot supply the new account's credited calendar date.
        if CredentialOwner.shared.snapshot.accountId == nil {
            let before = CredentialOwner.shared.snapshot
            let identity: CredentialIdentityResponse = try await get("/api/auth/identity")
            CredentialOwner.shared.confirm(accountId: identity.userId, ifStillCurrent: before)
        }
        try Task.checkCancellation()
        let owner = CredentialOwner.shared.snapshot
        guard owner.accountId == ownerId else { throw CancellationError() }
        var request = makeRequest(method: method, path: path)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if path == "/api/account", method == "DELETE" {
            request.setValue(ownerId, forHTTPHeaderField: "X-Expected-User-Id")
        } else {
            request.timeoutInterval = method == "POST" && path == "/api/encouragement" ? 35 :
                (path == "/api/journal/insights" && method == "POST" ? 30 : 10)
        }
        request.httpBody = body
        guard CredentialOwner.shared.isCurrent(owner) else { throw CancellationError() }
        let result = try await executeRaw(request)
        guard CredentialOwner.shared.isCurrent(owner), !Task.isCancelled else { throw CancellationError() }
        return result
    }

    // MARK: - Encouragement clips (#1290)

    public func encouragementStatus(ownerId: String) async throws -> EncouragementStatus {
        if let uiTestAPIStore { return try await uiTestAPIStore.encouragementStatus(ownerId: ownerId) }
        let (data, _) = try await accountTransport(method: "GET", path: "/api/encouragement", body: nil, ownerId: ownerId)
        let status = try JSONDecoder().decode(EncouragementStatus.self, from: data)
        guard status.ownerId == ownerId || (!status.configured && status.ownerId == nil) else { throw CancellationError() }
        return status
    }

    public func encouragementPreview(ownerId: String, message: String, consented: Bool) async throws -> EncouragementPreview {
        let request = try EncouragementRequest(ownerId: ownerId, message: message, consented: consented)
        if let uiTestAPIStore { return try await uiTestAPIStore.encouragementPreview(ownerId: ownerId) }
        let (audio, response) = try await accountTransport(
            method: "POST", path: "/api/encouragement", body: JSONEncoder().encode(request), ownerId: ownerId
        )
        return try EncouragementPreview(
            audio: audio, mimeType: response.mimeType,
            remaining: response.value(forHTTPHeaderField: "X-Previews-Remaining").flatMap { Int($0) }
        )
    }

    // MARK: - Owner-scoped journal reads and reflections (#112)

    public func getJournalThoughts(ownerId: String) async throws -> [ThoughtDTO] {
        let response: ThoughtsResponse = try await accountRequest(method: "GET", path: "/api/thoughts", ownerId: ownerId)
        return response.thoughts
    }

    public func getJournalInsightStatus(ownerId: String) async throws -> JournalInsightStatusDTO {
        try await accountRequest(method: "GET", path: "/api/journal/insights", ownerId: ownerId)
    }

    public func createJournalInsight(provider: JournalAIProvider, thoughtIds: [String], ownerId: String) async throws -> JournalInsightResponseDTO {
        guard !thoughtIds.isEmpty, thoughtIds.count <= 30,
              Set(thoughtIds.map { $0.lowercased() }).count == thoughtIds.count,
              thoughtIds.allSatisfy({ UUID(uuidString: $0) != nil }) else {
            throw APIError(status: 400, message: "Select 1–30 distinct journal notes")
        }
        return try await accountRequest(method: "POST", path: "/api/journal/insights", body: JSONEncoder().encode(JournalInsightConsentRequest(provider: provider, thoughtIds: thoughtIds)), ownerId: ownerId)
    }

    // MARK: - Failure reasons

    public func getFailureReason(date: String) async throws -> FailureReasonLookupDTO {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.getFailureReason(date: date)
        }
        return try await get("/api/failure-reasons?date=\(queryEncoded(date))")
    }

    public func submitFailureReason(_ request: SubmitFailureReasonRequest) async throws -> FailureReasonDTO {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.submitFailureReason(request)
        }
        let response: FailureReasonResponse = try await post("/api/failure-reasons", body: request)
        return response.failureReason
    }

    // MARK: - Buddy Sessions

    public func createBuddySession() async throws -> BuddySessionCreatedDTO {
        if uiTestAPIStore != nil {
            throw UITestAPIStore.unavailableBuddyEndpoint("createBuddySession")
        }
        let response: CreateBuddySessionResponse = try await post("/api/buddy/sessions", body: Optional<String>.none)
        return response.session
    }

    public func joinBuddySession(token: String) async throws -> String {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.joinBuddySession(token: token)
        }
        let response: JoinBuddySessionResponse = try await post(
            "/api/buddy/sessions/join",
            body: JoinBuddySessionRequest(token: token)
        )
        return response.sessionId
    }

    public func getBuddySnapshot(sessionId: String) async throws -> BuddySnapshotDTO {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.getBuddySnapshot(sessionId: sessionId)
        }
        let response: BuddySnapshotResponse = try await get("/api/buddy/sessions/\(sessionId)")
        return response.snapshot
    }

    public func getBuddyMeetingToken(sessionId: String) async throws -> String {
        if uiTestAPIStore != nil {
            throw UITestAPIStore.unavailableBuddyEndpoint("getBuddyMeetingToken")
        }
        let response: BuddyMeetingTokenResponse = try await post(
            "/api/buddy/sessions/\(sessionId)/meeting-token",
            body: Optional<String>.none
        )
        return response.token
    }

    public func setBuddyReady(sessionId: String, ready: Bool) async throws {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.setBuddyReady(sessionId: sessionId, ready: ready)
        }
        _ = try await patch(
            "/api/buddy/sessions/\(sessionId)/ready",
            body: SetBuddyReadyRequest(ready: ready)
        ) as BuddyBooleanResponse
    }

    public func startBuddySession(sessionId: String) async throws {
        if uiTestAPIStore != nil {
            throw UITestAPIStore.unavailableBuddyEndpoint("startBuddySession")
        }
        _ = try await post(
            "/api/buddy/sessions/\(sessionId)/start",
            body: Optional<String>.none
        ) as StartBuddySessionResponse
    }

    public func leaveBuddySession(sessionId: String) async throws {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.leaveBuddySession(sessionId: sessionId)
        }
        _ = try await post(
            "/api/buddy/sessions/\(sessionId)/leave",
            body: Optional<String>.none
        ) as BuddyBooleanResponse
    }

    public func cancelBuddySession(sessionId: String) async throws {
        if let uiTestAPIStore {
            return try await uiTestAPIStore.cancelBuddySession(sessionId: sessionId)
        }
        _ = try await post(
            "/api/buddy/sessions/\(sessionId)/cancel",
            body: Optional<String>.none
        ) as BuddyBooleanResponse
    }

    public func recordBuddyPersonalSession(
        sessionId: String,
        request: RecordBuddyPersonalSessionRequest
    ) async throws -> SessionDTO {
        if uiTestAPIStore != nil {
            throw UITestAPIStore.unavailableBuddyEndpoint("recordBuddyPersonalSession")
        }
        let response: RecordBuddyPersonalSessionResponse = try await post(
            "/api/buddy/sessions/\(sessionId)/record-personal-session",
            body: request
        )
        return response.session
    }

    /// Unified multi-buddy calendar (`GET /api/buddy/sessions/calendar`).
    public func getBuddyCalendar(
        from: String? = nil,
        to: String? = nil,
        limit: Int? = nil,
        offset: Int? = nil
    ) async throws -> BuddyCalendarListResponse {
        if uiTestAPIStore != nil {
            throw UITestAPIStore.unavailableBuddyEndpoint("getBuddyCalendar")
        }
        return try await get(buddyCalendarPath("/api/buddy/sessions/calendar", from: from, to: to, limit: limit, offset: offset))
    }

    /// Per-buddy shared calendar (`GET /api/buddy/sessions/calendar/{buddyId}`).
    public func getBuddyCalendarForBuddy(
        buddyId: String,
        from: String? = nil,
        to: String? = nil,
        limit: Int? = nil,
        offset: Int? = nil
    ) async throws -> BuddyCalendarListResponse {
        if uiTestAPIStore != nil {
            throw UITestAPIStore.unavailableBuddyEndpoint("getBuddyCalendarForBuddy")
        }
        return try await get(
            buddyCalendarPath(
                "/api/buddy/sessions/calendar/\(buddyId)",
                from: from,
                to: to,
                limit: limit,
                offset: offset
            )
        )
    }

    private func buddyCalendarPath(
        _ base: String,
        from: String?,
        to: String?,
        limit: Int?,
        offset: Int?
    ) -> String {
        var parts: [String] = []
        if let from { parts.append("from=\(queryEncoded(from))") }
        if let to { parts.append("to=\(queryEncoded(to))") }
        if let limit { parts.append("limit=\(limit)") }
        if let offset { parts.append("offset=\(offset)") }
        guard !parts.isEmpty else { return base }
        return "\(base)?\(parts.joined(separator: "&"))"
    }

    // MARK: - HTTP Helpers

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let request = makeRequest(method: "GET", path: path)
        return try await execute(request)
    }

    private func post<T: Decodable, B: Encodable>(_ path: String, body: B?) async throws -> T {
        var request = makeRequest(method: "POST", path: path)
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
        }
        return try await execute(request)
    }

    private func patch<T: Decodable, B: Encodable>(_ path: String, body: B) async throws -> T {
        var request = makeRequest(method: "PATCH", path: path)
        request.httpBody = try JSONEncoder().encode(body)
        return try await execute(request)
    }

    private func delete(_ path: String) async throws {
        let request = makeRequest(method: "DELETE", path: path)
        _ = try await executeRaw(request)
    }

    private func delete<B: Encodable>(_ path: String, body: B) async throws {
        var request = makeRequest(method: "DELETE", path: path)
        request.httpBody = try JSONEncoder().encode(body)
        _ = try await executeRaw(request)
    }

    /// Percent-encodes a query-string value, falling back to the raw value if
    /// encoding fails.
    private func queryEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
    }

    private func execute<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, _) = try await executeRaw(request)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func executeRaw(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError(status: 0, message: "Invalid response")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let errorBody = try? JSONDecoder().decode(ErrorResponse.self, from: data)
            throw APIError(
                status: httpResponse.statusCode,
                message: errorBody?.error ?? "Request failed",
                code: errorBody?.code
            )
        }
        return (data, httpResponse)
    }

    private func clearLocalSessionArtifacts() {
        Self.clearPersistedSessionArtifacts(session: session)
    }

    private func applyAuthorizationHeader(to request: inout URLRequest) {
        guard let token = AuthTokenStore.load(), !token.isEmpty else { return }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }

    private func makeRequest(method: String, path: String) -> URLRequest {
        // Use URL(string:relativeTo:) instead of appendingPathComponent so query strings
        // in `path` (e.g. "/api/foo?offset=0") are preserved rather than percent-encoded.
        let url = URL(string: path, relativeTo: baseURL)?.absoluteURL ?? baseURL.appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("ios", forHTTPHeaderField: "X-Still-Point-Client")
        applyAuthorizationHeader(to: &request)
        return request
    }
}

private struct SettingsPatchBody: Encodable {
    let isPublic: Bool?
    let username: String?
    let aphorismsEnabled: Bool?
    let attentionTrackingEnabled: Bool?
    let ambientSoundEnabled: Bool?
    let longSessionPeriod: SessionPeriod?

    init(
        isPublic: Bool? = nil,
        username: String? = nil,
        aphorismsEnabled: Bool? = nil,
        attentionTrackingEnabled: Bool? = nil,
        ambientSoundEnabled: Bool? = nil,
        longSessionPeriod: SessionPeriod? = nil
    ) {
        self.isPublic = isPublic
        self.username = username
        self.aphorismsEnabled = aphorismsEnabled
        self.attentionTrackingEnabled = attentionTrackingEnabled
        self.ambientSoundEnabled = ambientSoundEnabled
        self.longSessionPeriod = longSessionPeriod
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let isPublic { try c.encode(isPublic, forKey: .isPublic) }
        if let username { try c.encode(username, forKey: .username) }
        if let aphorismsEnabled { try c.encode(aphorismsEnabled, forKey: .aphorismsEnabled) }
        if let attentionTrackingEnabled { try c.encode(attentionTrackingEnabled, forKey: .attentionTrackingEnabled) }
        if let ambientSoundEnabled { try c.encode(ambientSoundEnabled, forKey: .ambientSoundEnabled) }
        if let longSessionPeriod { try c.encode(longSessionPeriod, forKey: .longSessionPeriod) }
    }

    private enum CodingKeys: String, CodingKey {
        case isPublic
        case username
        case aphorismsEnabled
        case attentionTrackingEnabled
        case ambientSoundEnabled
        case longSessionPeriod
    }
}

// MARK: - Error Types

public struct APIError: Error, LocalizedError {
    public let status: Int
    public let message: String
    public let code: String?

    public init(status: Int, message: String, code: String? = nil) {
        self.status = status
        self.message = message
        self.code = code
    }

    public var errorDescription: String? { message }
}

private struct ErrorResponse: Codable {
    let error: String
    let code: String?
}

/// Sends the sign-out's remote calls with captured credentials (#1250).
struct APIClientSignOutTransport: SignOutTransport {
    let baseURLProvider: @Sendable () async -> URL
    let isUITest: Bool

    /// No cookie storage, no cookie handling: nothing from or to the shared jar.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    func unregisterDevice(_ owed: OwedSignOut) async throws {
        if isUITest { return }
        var request = makeRequest(
            method: "DELETE", path: "/api/device-token", session: owed.session, baseURL: await baseURLProvider()
        )
        request.httpBody = try JSONEncoder().encode(
            DeviceTokenRegistrationRequest(token: owed.token, apnsEnvironment: owed.apnsEnvironment)
        )
        try await send(request)
    }

    func serverLogout(_ session: CapturedSession) async throws {
        if isUITest { return }
        let baseURL = await baseURLProvider()
        try await send(makeRequest(method: "POST", path: "/api/auth/logout", session: session, baseURL: baseURL))
    }

    func makeRequest(method: String, path: String, session: CapturedSession, baseURL: URL) -> URLRequest {
        let url = URL(string: path, relativeTo: baseURL)?.absoluteURL ?? baseURL.appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("ios", forHTTPHeaderField: "X-Still-Point-Client")
        if let token = session.bearerToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let cookie = session.cookieHeader {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        return request
    }

    private func send(_ request: URLRequest) async throws {
        let (_, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError(status: 0, message: "Invalid response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError(status: http.statusCode, message: "Request failed")
        }
    }
}

private struct IntentionWriteResponse: Decodable { let intention: IntentionDTO }
private struct IntentionPreferencesResponse: Decodable { let preferences: IntentionPreferencesDTO }
private struct IntentionNoteResponse: Decodable { let note: IntentionNoteDTO }
private struct IntentionDisconnectResponse: Decodable { let disconnected: Bool }

private struct CredentialIdentityResponse: Decodable { let userId: String }
