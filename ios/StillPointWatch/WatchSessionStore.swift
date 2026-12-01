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
}

struct WatchActiveSession: Codable, Equatable {
    var kind: String
    var startedAt: Date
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
        if loaded.refreshPracticeDay() {
            Self.store(loaded)
        }
        progress = loaded
    }

    func duration(for kind: WatchSessionKind) -> Int {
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
        progress.active = WatchActiveSession(kind: kind.rawValue, startedAt: date)
        persist()
    }

    /// The timer finished and the sitter tapped Save.
    func saveCompleted(_ kind: WatchSessionKind, startedAt: Date, now: Date = Date()) {
        let dayNumber = dayNumber(for: kind)
        let duration = duration(for: kind)
        let sessionDate = SessionCalendar.localTodayIsoDate(now: now)
        progress.sessions.append(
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
        if progress.sessions.count > Self.sessionCap {
            progress.sessions.removeFirst(progress.sessions.count - Self.sessionCap)
        }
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

    /// Leave a sit that has not been saved. The day counters stay put.
    func cancel() {
        progress.active = nil
        persist()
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
