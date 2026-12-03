import Foundation

// MARK: - Breath Phase

/// Which side of a breath the user is on.
///
/// Phase semantics: taps alternate inhale / exhale.
///   - tap 1 → registers the first inhale  → tapCount becomes 1 (odd) → phase becomes .exhale (waiting for exhale)
///   - tap 2 → registers first exhale      → tapCount becomes 2 (even) → phase becomes .inhale (one full breath done)
///   - tap 3 → registers second inhale     → tapCount becomes 3 (odd) → phase becomes .exhale
///   …
/// So `phase(forTaps:)` returns the *next expected* action:
///   even tapCount (incl. 0) → .inhale  (next tap should be an inhale)
///   odd  tapCount            → .exhale  (just inhaled, now exhale)
public enum BreathPhase {
    case inhale
    case exhale
}

// MARK: - BreathCounting

public enum BreathCounting {

    /// Number of complete breaths (1 breath = 1 inhale + 1 exhale = 2 taps).
    public static func breathCount(forTaps taps: Int) -> Int {
        taps / 2
    }

    /// The *next expected* breath phase given how many taps have been recorded.
    ///
    /// - Even tapCount (0, 2, 4, …): inhale is next.
    /// - Odd tapCount (1, 3, 5, …): exhale is next.
    public static func phase(forTaps taps: Int) -> BreathPhase {
        taps % 2 == 0 ? .inhale : .exhale
    }

    /// Elapsed whole seconds since `start`, clamped to a minimum of 0.
    ///
    /// Uses wall-clock difference so it survives backgrounding without drift.
    public static func elapsedSeconds(since start: Date, now: Date = Date()) -> Int {
        max(0, Int(now.timeIntervalSince(start)))
    }

    /// Format a second count as "M:SS" or "MM:SS".
    ///
    /// Examples:
    ///   0   → "0:00"
    ///   65  → "1:05"
    ///   600 → "10:00"
    public static func elapsedDisplay(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let minutes = s / 60
        let secs = s % 60
        return "\(minutes):\(String(format: "%02d", secs))"
    }
}

// MARK: - BreathCountingRun

/// One breath-counting sit in progress, as a value that can be stored.
///
/// The watch (#427) writes this to disk on every tap, so a suspended or
/// relaunched app comes back with the same count and the same start time.
/// Elapsed time is always read from the wall clock against `startedAt`, never
/// accumulated from timer ticks, so wrist-down or backgrounding cannot drift it.
public struct BreathCountingRun: Codable, Equatable, Sendable {
    /// Taps recorded so far (one per inhale or exhale).
    public private(set) var tapCount: Int
    /// Set by the first tap. Nil until the sitter starts.
    public private(set) var startedAt: Date?

    /// A run that has not started: no taps, no clock.
    public init() {
        tapCount = 0
        startedAt = nil
    }

    private enum CodingKeys: String, CodingKey {
        case tapCount
        case startedAt
    }

    /// Stored data is normalised the same way `recordTap` keeps it: taps are
    /// never negative, and taps without a start time (which no tap can
    /// produce) read as a run that has not started.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let start = try container.decodeIfPresent(Date.self, forKey: .startedAt)
        let taps = try container.decodeIfPresent(Int.self, forKey: .tapCount) ?? 0
        startedAt = start
        tapCount = start == nil ? 0 : max(0, taps)
    }

    /// Whether the first tap has started the clock.
    public var hasStarted: Bool { startedAt != nil }

    public var breathCount: Int { BreathCounting.breathCount(forTaps: tapCount) }

    /// The next expected action (see `BreathPhase`).
    public var phase: BreathPhase { BreathCounting.phase(forTaps: tapCount) }

    /// Record one tap. The first tap starts the count-up clock at `date`.
    public mutating func recordTap(at date: Date = Date()) {
        if startedAt == nil {
            startedAt = date
        }
        tapCount += 1
    }

    /// Whole seconds since the first tap; 0 before it.
    public func elapsedSeconds(now: Date = Date()) -> Int {
        guard let startedAt else { return 0 }
        return BreathCounting.elapsedSeconds(since: startedAt, now: now)
    }

    /// What End saves, or nil when there is nothing to keep. Same rule as the
    /// iPhone's `completeBreathSession`: a sit with no elapsed second and no
    /// whole breath is dropped.
    public func finish(now: Date = Date()) -> (elapsedSeconds: Int, breathCount: Int)? {
        let elapsed = elapsedSeconds(now: now)
        guard elapsed > 0 || breathCount > 0 else { return nil }
        return (elapsed, breathCount)
    }
}
