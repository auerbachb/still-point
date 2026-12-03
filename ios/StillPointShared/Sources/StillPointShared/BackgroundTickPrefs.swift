import Foundation

/// Device-local preference: keep the sit's sounds (tick, interval chimes, completion)
/// playing when the app backgrounds or the screen locks (#722).
///
/// Off by default, so the engine keeps pausing on background exactly as before.
public enum BackgroundTickPrefs {
    /// iOS UserDefaults key (`sp_` prefix, matching the other local preferences).
    public static let keepTickingWhileLockedKey = "sp_keepTickingWhileLocked"

    /// `true` when the user opted in to sounds continuing while locked. Defaults to `false`.
    public static func keepTickingWhileLocked(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: keepTickingWhileLockedKey)
    }

    public static func setKeepTickingWhileLocked(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: keepTickingWhileLockedKey)
    }

    /// Wipes the persisted preference. Used by UI-test reset paths.
    public static func resetPersistedPrefs(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: keepTickingWhileLockedKey)
    }

    /// Pure decision for `AudioEngine.handleDidEnterBackground()`: pause the engine on
    /// background unless the user opted in to keep sounds playing while locked.
    public static func shouldPauseEngineOnBackground(keepTickingWhileLocked: Bool) -> Bool {
        !keepTickingWhileLocked
    }
}
