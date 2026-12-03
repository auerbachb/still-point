import Foundation
import Testing
@testable import StillPointShared

/// #427: the stored breath-counting run the watch keeps across wrist-down,
/// suspension and relaunch.
struct BreathCountingRunTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func newRunHasNotStarted() {
        let run = BreathCountingRun()
        #expect(!run.hasStarted)
        #expect(run.tapCount == 0)
        #expect(run.breathCount == 0)
        #expect(run.phase == .inhale)
        #expect(run.elapsedSeconds(now: start.addingTimeInterval(500)) == 0)
    }

    @Test func firstTapStartsTheClock() {
        var run = BreathCountingRun()
        run.recordTap(at: start)
        #expect(run.hasStarted)
        #expect(run.startedAt == start)
        #expect(run.tapCount == 1)
        #expect(run.phase == .exhale)
        #expect(run.breathCount == 0)
    }

    @Test func laterTapsDoNotMoveTheStart() {
        var run = BreathCountingRun()
        run.recordTap(at: start)
        run.recordTap(at: start.addingTimeInterval(4))
        run.recordTap(at: start.addingTimeInterval(9))
        #expect(run.startedAt == start)
        #expect(run.tapCount == 3)
        #expect(run.breathCount == 1)
        #expect(run.phase == .exhale)
    }

    @Test func countAndPhaseAlternatePerTap() {
        var run = BreathCountingRun()
        var phases: [BreathPhase] = []
        var counts: [Int] = []
        for second in 0..<6 {
            run.recordTap(at: start.addingTimeInterval(Double(second)))
            phases.append(run.phase)
            counts.append(run.breathCount)
        }
        #expect(phases == [.exhale, .inhale, .exhale, .inhale, .exhale, .inhale])
        #expect(counts == [0, 1, 1, 2, 2, 3])
    }

    @Test func elapsedIsWallClockFromFirstTap() {
        var run = BreathCountingRun()
        run.recordTap(at: start)
        #expect(run.elapsedSeconds(now: start) == 0)
        #expect(run.elapsedSeconds(now: start.addingTimeInterval(65.9)) == 65)
        // A clock read before the start (clock change) clamps to 0.
        #expect(run.elapsedSeconds(now: start.addingTimeInterval(-30)) == 0)
    }

    @Test func storedRunRoundTripsAndKeepsElapsed() throws {
        // Wrist down for ten minutes with the app suspended: the run is read
        // back from disk and the elapsed time still counts from the first tap.
        var run = BreathCountingRun()
        run.recordTap(at: start)
        run.recordTap(at: start.addingTimeInterval(3))
        run.recordTap(at: start.addingTimeInterval(6))
        let data = try JSONEncoder().encode(run)
        var restored = try JSONDecoder().decode(BreathCountingRun.self, from: data)
        #expect(restored == run)
        #expect(restored.elapsedSeconds(now: start.addingTimeInterval(600)) == 600)
        restored.recordTap(at: start.addingTimeInterval(601))
        #expect(restored.breathCount == 2)
        #expect(restored.startedAt == start)
    }

    @Test func decodingNormalisesImpossibleStoredState() throws {
        let noStart = try JSONDecoder().decode(
            BreathCountingRun.self,
            from: Data(#"{"tapCount":4}"#.utf8)
        )
        #expect(noStart == BreathCountingRun())
        let negative = try JSONDecoder().decode(
            BreathCountingRun.self,
            from: Data(#"{"tapCount":-3,"startedAt":0}"#.utf8)
        )
        #expect(negative.tapCount == 0)
        #expect(negative.hasStarted)
    }

    @Test func finishWithNothingToSaveIsNil() {
        #expect(BreathCountingRun().finish(now: start) == nil)
        var oneTap = BreathCountingRun()
        oneTap.recordTap(at: start)
        // One tap, ended within the same second: no breath, no elapsed second.
        #expect(oneTap.finish(now: start.addingTimeInterval(0.5)) == nil)
    }

    @Test func finishReportsElapsedAndBreaths() throws {
        var run = BreathCountingRun()
        for second in 0..<8 {
            run.recordTap(at: start.addingTimeInterval(Double(second) * 2))
        }
        let result = try #require(run.finish(now: start.addingTimeInterval(61)))
        #expect(result.elapsedSeconds == 61)
        #expect(result.breathCount == 4)
    }

    @Test func finishKeepsAQuickWholeBreath() throws {
        var run = BreathCountingRun()
        run.recordTap(at: start)
        run.recordTap(at: start.addingTimeInterval(0.4))
        let result = try #require(run.finish(now: start.addingTimeInterval(0.6)))
        #expect(result.elapsedSeconds == 0)
        #expect(result.breathCount == 1)
    }
}
