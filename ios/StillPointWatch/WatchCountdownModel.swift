import Combine
import Foundation
import StillPointShared

/// Wall-clock countdown. Each tick asks `SessionTickLogic` what the phone's
/// sit would owe, and plays the haptic part. The cursor is seeded at the
/// current elapsed time so reopening the app does not replay the cues it missed.
@MainActor
final class WatchCountdownModel: ObservableObject {
    @Published private(set) var remaining: Int
    @Published private(set) var finished = false

    let startedAt: Date
    let totalSeconds: Int

    private var cursor: SessionTickLogic.Cursor
    private var timer: Timer?
    private let runtime = WatchRuntimeSession()
    private var didFinish = false

    init(startedAt: Date, totalSeconds: Int) {
        self.startedAt = startedAt
        self.totalSeconds = max(totalSeconds, 1)
        let elapsed = Date().timeIntervalSince(startedAt)
        cursor = SessionTickLogic.Cursor.resuming(
            at: min(elapsed, Double(self.totalSeconds)),
            totalSeconds: self.totalSeconds,
            hapticIntervalSeconds: WatchHaptics.prefs.hapticInterval.seconds
        )
        remaining = FocusActivity.remainingSeconds(
            startedAt: startedAt,
            now: Date(),
            goalSeconds: self.totalSeconds
        )
    }

    func start() {
        runtime.start()
        tick()
        guard timer == nil, !didFinish else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        runtime.stop()
    }

    private func tick(now: Date = Date()) {
        guard !didFinish else { return }
        let elapsed = now.timeIntervalSince(startedAt)
        let outcome = SessionTickLogic.advance(
            to: elapsed,
            totalSeconds: totalSeconds,
            prefs: WatchHaptics.prefs,
            isAbandoned: false,
            cursor: cursor
        )
        cursor = outcome.cursor
        if let haptic = outcome.effects.haptic {
            WatchHaptics.play(haptic)
        }
        if outcome.completedNaturally {
            didFinish = true
            finished = true
            remaining = 0
            timer?.invalidate()
            timer = nil
            return
        }
        remaining = FocusActivity.remainingSeconds(
            startedAt: startedAt,
            now: now,
            goalSeconds: totalSeconds
        )
    }
}
