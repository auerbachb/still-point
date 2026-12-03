import Combine
import Foundation
import StillPointShared

/// One finished sit kept on the watch. This is the watch's own log. It is not
/// uploaded and it does not read the iPhone account.
struct WatchSavedSession: Codable, Equatable, Identifiable {
    var id: UUID
    var kind: String
    var sessionType: String
    var track: String
    var dayNumber: Int
    var durationSeconds: Int
    var completed: Bool
    var sessionDate: String
    var savedAt: Date
    /// Whole breaths counted in a breath sit (#427). Nil for every other sit,
    /// and for sits stored before this field existed.
    var breathCount: Int?
}

struct WatchActiveSession: Codable, Equatable {
    var kind: String
    var startedAt: Date
    /// Goal captured when the sit started. Optional so a sit stored before this
    /// field existed still decodes; the store fills it in before recovery runs.
    var durationSeconds: Int?
}

/// Local day counters. Lengths come from `StillPoint` / `DurationRecovery`,
/// the same functions the iPhone uses. Day 1 is the starting point because the
/// watch has no signed-in user to read `currentDay` from.
struct WatchProgress: Codable, Equatable {
    var primaryDay: Int = 1
    var secondTrackDay: Int = 1
    var focusActivityDay: Int = 1
    var recoveryTargetDay: Int?
    var recoveryCurrentStep: Int?
    var recoveryTotalSteps: Int?
    /// Practice date of the last saved morning sit, `YYYY-MM-DD` local.
    var lastMorningCompletionDate: String?
    var active: WatchActiveSession?
    /// Breath-counting sit in progress (#427), written on every tap so a
    /// suspended or relaunched app restores the count and the start time.
    var activeBreath: BreathCountingRun?
    var sessions: [WatchSavedSession] = []

    var recoveryFields: DurationRecovery.RecoveryFields {
        DurationRecovery.RecoveryFields(
            recoveryTargetDay: recoveryTargetDay,
            recoveryCurrentStep: recoveryCurrentStep,
            recoveryTotalSteps: recoveryTotalSteps
        )
    }

    /// Starts miss-a-day recovery for the morning sit when the shared rule says
    /// so. Returns whether the stored recovery fields changed.
    mutating func refreshPracticeDay(now: Date = Date()) -> Bool {
        let today = SessionCalendar.localIsoDate(now: now)
        guard let started = DurationRecovery.detectMissedDayGap(
            lastCompletedSessionDate: lastMorningCompletionDate,
            todayIso: today,
            currentDay: max(primaryDay, 1),
            recovery: recoveryFields
        ) else { return false }
        recoveryTargetDay = started.recoveryTargetDay
        recoveryCurrentStep = started.recoveryCurrentStep
        recoveryTotalSteps = started.recoveryTotalSteps
        return true
    }
}

/// Durations, the in-progress sit, and Save. Persisted in the watch's
/// `UserDefaults`. Saving a completed standard or focus sit steps the same
/// counters the phone steps (`advanceProgression`, `advanceSecondTrackDay`,
/// `advanceFocusActivityDay`). Quick minute does not step a day.
@MainActor
final class WatchSessionStore: ObservableObject {
    @Published private(set) var progress: WatchProgress

    private static let storageKey = "stillpoint.watch.progress.v1"
    private static let sessionCap = 200

    init() {
        var loaded = Self.load()
        // Stamp the in-progress goal before recovery, so a relaunch on a later
        // day does not rewrite the sit that is already on the clock.
        var changed = Self.stampStartedDurationIfMissing(&loaded)
        if loaded.refreshPracticeDay() {
            changed = true
        }
        if changed {
            Self.store(loaded)
        }
        progress = loaded
    }

    /// A suspended watch keeps this object alive, so `init` does not run when
    /// the app becomes active on a later day. Missed-day recovery is idempotent
    /// once it has started.
    func refreshPracticeDayIfNeeded(now: Date = Date()) {
        var updated = progress
        guard updated.refreshPracticeDay(now: now) else { return }
        progress = updated
        persist()
    }

    func duration(for kind: WatchSessionKind) -> Int {
        Self.duration(for: kind, progress: progress)
    }

    /// Length the open sit started with. Falls back to the current plan only
    /// when nothing is in progress.
    func goalSeconds(for kind: WatchSessionKind) -> Int {
        if let active = progress.active,
           active.kind == kind.rawValue,
           let seconds = active.durationSeconds {
            return seconds
        }
        return duration(for: kind)
    }

    private static func duration(for kind: WatchSessionKind, progress: WatchProgress) -> Int {
        switch kind {
        case .morning:
            return DurationRecovery.sessionDurationForUser(
                sessionType: .standard,
                currentDay: max(progress.primaryDay, 1),
                recovery: progress.recoveryFields
            )
        case .afternoon:
            // The second track has no recovery ramp. Same call as
            // `AppViewModel.secondTrackDuration`.
            return StillPoint.duration(forDay: max(progress.secondTrackDay, 1))
        case .quick:
            return StillPoint.duration(for: .quick, day: max(progress.primaryDay, 1))
        case .focus:
            return StillPoint.duration(for: .focus, day: max(progress.focusActivityDay, 1))
        }
    }

    private static func stampStartedDurationIfMissing(_ progress: inout WatchProgress) -> Bool {
        guard var active = progress.active,
              active.durationSeconds == nil,
              let kind = WatchSessionKind(rawValue: active.kind) else { return false }
        active.durationSeconds = duration(for: kind, progress: progress)
        progress.active = active
        return true
    }

    func lengthLabel(for kind: WatchSessionKind) -> String {
        FocusActivity.countdownDisplay(duration(for: kind))
    }

    var activeKind: WatchSessionKind? {
        progress.active.flatMap { WatchSessionKind(rawValue: $0.kind) }
    }

    var activeStartedAt: Date? {
        progress.active?.startedAt
    }

    func begin(_ kind: WatchSessionKind, at date: Date = Date()) {
        progress.active = WatchActiveSession(
            kind: kind.rawValue,
            startedAt: date,
            durationSeconds: duration(for: kind)
        )
        persist()
        WatchHaptics.started()
    }

    /// The timer finished and the sitter tapped Save.
    func saveCompleted(_ kind: WatchSessionKind, startedAt: Date, now: Date = Date()) {
        let dayNumber = dayNumber(for: kind)
        let duration = goalSeconds(for: kind)
        let sessionDate = SessionCalendar.localTodayIsoDate()
        appendSaved(
            WatchSavedSession(
                id: UUID(),
                kind: kind.rawValue,
                sessionType: kind.sessionType.rawValue,
                track: kind.track.rawValue,
                dayNumber: dayNumber,
                durationSeconds: duration,
                completed: true,
                sessionDate: sessionDate,
                savedAt: now
            )
        )
        switch kind {
        case .morning:
            let next = DurationRecovery.advanceProgression(
                sessionType: .standard,
                completed: true,
                state: DurationRecovery.ProgressionState(
                    currentDay: max(progress.primaryDay, 1),
                    recovery: progress.recoveryFields
                )
            )
            progress.primaryDay = next.currentDay
            progress.recoveryTargetDay = next.recoveryTargetDay
            progress.recoveryCurrentStep = next.recoveryCurrentStep
            progress.recoveryTotalSteps = next.recoveryTotalSteps
            progress.lastMorningCompletionDate = sessionDate
        case .afternoon:
            progress.secondTrackDay = StillPoint.advanceSecondTrackDay(
                sessionType: .standard,
                completed: true,
                secondTrackDay: max(progress.secondTrackDay, 1)
            )
        case .quick:
            break
        case .focus:
            progress.focusActivityDay = StillPoint.advanceFocusActivityDay(
                sessionType: .focus,
                completed: true,
                focusActivityDay: max(progress.focusActivityDay, 1)
            )
        }
        progress.active = nil
        persist()
    }

    // MARK: - Breath counting (#427)

    var breathRun: BreathCountingRun? {
        progress.activeBreath
    }

    /// Open the breath screen. Keeps a run that is already open.
    func beginBreath() {
        guard progress.activeBreath == nil else { return }
        progress.activeBreath = BreathCountingRun()
        persist()
    }

    /// One tap on the breath screen. The first tap starts the clock.
    @discardableResult
    func recordBreathTap(at date: Date = Date()) -> BreathCountingRun {
        var run = progress.activeBreath ?? BreathCountingRun()
        run.recordTap(at: date)
        progress.activeBreath = run
        persist()
        return run
    }

    /// End tapped. Saves the sit when there is something to keep, by the same
    /// rule as the iPhone's `completeBreathSession`. A breath sit does not
    /// step a day counter, as on the iPhone. Returns the saved row, if any.
    @discardableResult
    func endBreath(now: Date = Date()) -> WatchSavedSession? {
        defer {
            progress.activeBreath = nil
            persist()
        }
        guard let result = progress.activeBreath?.finish(now: now) else { return nil }
        let saved = WatchSavedSession(
            id: UUID(),
            kind: Self.breathKind,
            sessionType: SessionType.breath.rawValue,
            track: Track.primary.rawValue,
            dayNumber: max(progress.primaryDay, 1),
            durationSeconds: max(result.elapsedSeconds, 1),
            completed: true,
            sessionDate: SessionCalendar.localIsoDate(now: now),
            savedAt: now,
            breathCount: result.breathCount
        )
        appendSaved(saved)
        return saved
    }

    static let breathKind = "breath"

    /// Leave a sit that has not been saved. The day counters stay put.
    func cancel() {
        progress.active = nil
        persist()
    }

    private func appendSaved(_ session: WatchSavedSession) {
        progress.sessions.append(session)
        if progress.sessions.count > Self.sessionCap {
            progress.sessions.removeFirst(progress.sessions.count - Self.sessionCap)
        }
    }

    private func dayNumber(for kind: WatchSessionKind) -> Int {
        switch kind {
        case .morning, .quick:
            return max(progress.primaryDay, 1)
        case .afternoon:
            return max(progress.secondTrackDay, 1)
        case .focus:
            return max(progress.focusActivityDay, 1)
        }
    }

    private func persist() {
        Self.store(progress)
    }

    private static func load() -> WatchProgress {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(WatchProgress.self, from: data) else {
            return WatchProgress()
        }
        return decoded
    }

    private static func store(_ progress: WatchProgress) {
        guard let data = try? JSONEncoder().encode(progress) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
