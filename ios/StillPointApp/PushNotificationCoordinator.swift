import Foundation
import StillPointShared
import UIKit
import UserNotifications

final class PushNotificationCoordinator: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static let shared = PushNotificationCoordinator()

    /// Invoked when the user opens a push notification (or cold-starts from one).
    var deepLinkHandler: ((URL) -> Void)? {
        didSet {
            deliverPendingDeepLinkIfNeeded()
        }
    }

    private var pendingDeepLinkURL: URL?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        BackgroundRefreshScheduler.registerIfNeeded()
        if let userInfo = launchOptions?[.remoteNotification] as? [AnyHashable: Any] {
            queueOrDeliverDeepLink(from: userInfo)
        }
        return true
    }

    func requestAuthorizationAndRegister() {
        guard ProcessInfo.processInfo.environment["SP_UI_TEST_MODE"] != "1" else { return }

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, error in
            if let error {
                print("Push notification authorization failed: \(error.localizedDescription)")
                return
            }

            guard granted else { return }
            DispatchQueue.main.async {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    /// Re-uploads the device token when the user already granted permission (e.g. after login).
    func registerIfAlreadyAuthorized() {
        guard ProcessInfo.processInfo.environment["SP_UI_TEST_MODE"] != "1" else { return }

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            DispatchQueue.main.async {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let token = deviceToken.map { String(format: "%02.2hhx", $0) }.joined()
        let environment = apnsEnvironment()
        Task {
            do {
                _ = try await APIClient.shared.registerDeviceToken(
                    DeviceTokenRegistrationRequest(token: token, apnsEnvironment: environment)
                )
                DeviceTokenStore.save(token: token, apnsEnvironment: environment)
                // #1250: an unregister still owed for this same token (an offline
                // sign-out) must not fire after the user re-registered it.
                await SignOutRemote.shared.get().supersede(token: token, apnsEnvironment: environment)
            } catch {
                print("Device token registration failed: \(error.localizedDescription)")
            }
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        print("Remote notification registration failed: \(error.localizedDescription)")
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // Suppress foreground presentation while a sit is in progress when the
        // opt-in is on (#431). Returning empty options drops the banner/sound.
        if await SessionNotificationSuppressionController.shouldSuppressPresentation {
            return []
        }
        return [.banner, .sound, .badge]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        queueOrDeliverDeepLink(from: response.notification.request.content.userInfo)
    }

    func getAuthorizationStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    private func queueOrDeliverDeepLink(from userInfo: [AnyHashable: Any]) {
        guard let url = deepLinkURL(from: userInfo) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.deliverDeepLink(url)
        }
    }

    private func deliverDeepLink(_ url: URL) {
        if let handler = deepLinkHandler {
            handler(url)
        } else {
            pendingDeepLinkURL = url
        }
    }

    private func deliverPendingDeepLinkIfNeeded() {
        guard let url = pendingDeepLinkURL, let handler = deepLinkHandler else { return }
        pendingDeepLinkURL = nil
        handler(url)
    }

    private func deepLinkURL(from userInfo: [AnyHashable: Any]) -> URL? {
        if let deepLink = userInfo["deepLink"] as? String, let url = URL(string: deepLink) {
            return url
        }
        if let type = userInfo["type"] as? String, type == "daily_reminder" {
            return URL(string: "stillpoint://home")
        }
        return nil
    }

    func unregisterCurrentDeviceToken() async throws {
        guard let storedToken = DeviceTokenStore.load() else { return }
        try await APIClient.shared.unregisterDeviceToken(
            DeviceTokenRegistrationRequest(
                token: storedToken.token,
                apnsEnvironment: storedToken.apnsEnvironment
            )
        )
        DeviceTokenStore.clear()
    }

    func clearStoredDeviceToken() {
        DeviceTokenStore.clear()
    }

    private func apnsEnvironment() -> String {
        guard let profilePath = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"),
              let profile = try? String(contentsOfFile: profilePath, encoding: .isoLatin1) else {
            return "production"
        }

        guard let environment = ApnsEnvironmentParser.parse(fromProfileString: profile) else {
            assertionFailure("Unable to read APNs environment from embedded provisioning profile")
            return "production"
        }

        return environment
    }
}

// MARK: - Sign-out (#1250)

/// Holds the one `SignOutCoordinator`, built on first use because its transport
/// needs the API client's base URL, which an actor read provides.
private actor SignOutRemote {
    static let shared = SignOutRemote()
    private var coordinator: SignOutCoordinator?

    func get() async -> SignOutCoordinator {
        if let coordinator { return coordinator }
        // The transport reads the base URL at send time, so this one instance stays
        // correct across `setBaseURL(_:)`. Re-checked after the await: two callers
        // can both get here while the first is suspended.
        let transport = await APIClient.shared.signOutTransport()
        if let coordinator { return coordinator }
        let created = SignOutCoordinator(store: KeychainOwedSignOutStore(), transport: transport)
        coordinator = created
        return created
    }
}

/// Set for the local half of a sign-out, so a second tap cannot interleave with the
/// first and capture an already-cleared session that owes nothing.
@MainActor private var signOutInProgress = false

extension PushNotificationCoordinator {
    /// Settings "Log Out". Signs out locally without waiting on the network, then
    /// sends the device-token unregister and server logout best-effort with the
    /// credentials captured before they were cleared.
    ///
    /// Order matters: capture and clear the credentials first (one actor step, no
    /// network), persist what is owed, then flip the UI. Credentials captured later
    /// could belong to whoever signs in next.
    @MainActor
    func signOut(appVM: AppViewModel) async {
        guard !signOutInProgress else { return }
        signOutInProgress = true
        defer { signOutInProgress = false }
        EncouragementAccess.shared.clear()
        let session = await APIClient.shared.endSessionLocally()
        // Cleared synchronously so a new account registers its own token; the owed
        // record below carries this one.
        let stored = DeviceTokenStore.load()
        DeviceTokenStore.clear()
        let coordinator = await SignOutRemote.shared.get()
        if let stored {
            await coordinator.record(OwedSignOut(
                session: session,
                token: stored.token,
                apnsEnvironment: stored.apnsEnvironment
            ))
        }
        appVM.didLogout()
        Task.detached {
            await coordinator.drain(endingSession: session)
        }
    }

    /// Launch/foreground: sends an unregister a past sign-out could not deliver.
    func retryOwedSignOut() async {
        await SignOutRemote.shared.get().drain()
    }
}
