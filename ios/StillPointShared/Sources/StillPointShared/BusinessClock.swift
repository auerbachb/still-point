import Foundation

/// The clock every business-date decision reads (issue #1204): the practice day, the
/// 6:00 grace cutoff, History's "today", the widget snapshot's day.
///
/// Production reads the system clock, so behaviour there is unchanged. A UI-test
/// launch (`SP_UI_TEST_MODE`) may set `SP_UI_TEST_NOW` (ISO 8601) to start the
/// clock at a known instant, so a test can land just after local midnight or at
/// 6:00. The clock is anchored, not frozen: it advances in real time from that
/// instant, so a sit still runs its real duration. `SP_UI_TEST_TIME_ZONE` (an
/// identifier such as `America/New_York`) picks the zone local days are read in.
///
/// Real-time work (timers, audio, network, scheduling) keeps `Date()`.
public enum BusinessClock {
    /// A clock that reads `anchor` at `anchorInstant` and then follows `instant`.
    /// `ContinuousClock` keeps counting while the device sleeps, as the wall clock does.
    struct Anchored: Sendable {
        let anchor: Date
        let anchorInstant: ContinuousClock.Instant

        func now(at instant: ContinuousClock.Instant) -> Date {
            let elapsed = anchorInstant.duration(to: instant)
            let seconds = Double(elapsed.components.seconds)
                + Double(elapsed.components.attoseconds) / 1e18
            return anchor.addingTimeInterval(max(0, seconds))
        }
    }

    private static let anchored: Anchored? = {
        let config = UITestConfig.from(environment: ProcessInfo.processInfo.environment)
        // Local days resolve through `Calendar.current`, which reads the default
        // zone. Setting it once makes every `.current` default follow the override.
        if let zone = config?.timeZone {
            NSTimeZone.default = zone
        }
        return config?.fixedNow.map {
            Anchored(anchor: $0, anchorInstant: .now)
        }
    }()

    /// The current business instant: the system clock unless a UI-test launch set one.
    public static var now: Date {
        guard let anchored else { return Date() }
        return anchored.now(at: .now)
    }

    /// Applies the UI-test time-zone override. Call once at launch, before any
    /// local day is read. A no-op outside UI-test mode.
    public static func configureForProcess() {
        _ = anchored
    }

    /// Parses `SP_UI_TEST_NOW`. ISO 8601 with an offset or `Z`; without one, the
    /// wall-clock time is read in `timeZone` (else the current zone).
    static func parseInstant(_ value: String, timeZone: TimeZone?) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: trimmed) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: trimmed) { return date }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = timeZone ?? .current
        local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return local.date(from: trimmed)
    }
}
