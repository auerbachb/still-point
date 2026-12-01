import WatchKit

/// Keeps a sit running after the wrist drops.
///
/// Mindfulness sessions stay frontmost for up to one hour
/// (`WKBackgroundModes` = `mindfulness`). A focus goal longer than that can
/// be suspended; the countdown is read from the wall clock, so reopening the
/// app catches up. Leaving the app with the Digital Crown ends the session.
final class WatchRuntimeSession: NSObject, WKExtendedRuntimeSessionDelegate {
    private var session: WKExtendedRuntimeSession?

    func start() {
        guard session == nil else { return }
        let session = WKExtendedRuntimeSession()
        session.delegate = self
        self.session = session
        session.start()
    }

    func stop() {
        session?.invalidate()
        session = nil
    }

    func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    func extendedRuntimeSession(
        _ extendedRuntimeSession: WKExtendedRuntimeSession,
        didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
        error: Error?
    ) {
        session = nil
    }
}
