import Foundation
import Testing
@testable import StillPointShared

struct HapticPlaybackTests {

    @Test func testCoreHapticsIsPreferredWhenTheHardwareSupportsIt() {
        #expect(HapticPlayback.prefersCoreHaptics(hardwareSupportsCoreHaptics: true))
    }

    @Test func testSystemFeedbackIsTheFallbackWithoutCoreHaptics() {
        #expect(!HapticPlayback.prefersCoreHaptics(hardwareSupportsCoreHaptics: false))
    }

    /// #1221: Core Haptics clamps intensity to 0...1, and 1 is the maximum
    /// output. Sharpness 0 is the heavy timbre. UIKit impact intensity clamps
    /// to the same ceiling.
    @Test func testStrengthConstantsSitAtTheApiCeiling() {
        #expect(HapticPlayback.maximumIntensity == 1)
        #expect(HapticPlayback.heavySharpness == 0)
        #expect(HapticPlayback.maximumImpactIntensity == 1)
        #expect((0...1).contains(HapticPlayback.maximumIntensity))
        #expect((0...1).contains(HapticPlayback.heavySharpness))
        #expect((0...1).contains(HapticPlayback.maximumImpactIntensity))
    }

    /// #1221: the every-second pulse was a weak transient (intensity 0.45).
    /// It is now one sustained heavy transient — a single short continuous
    /// event at the ceiling, not a second hit added beside the old tap.
    @Test func testThePulseIsOneSustainedHeavyTransientAtFullStrength() {
        let pulse = HapticPlayback.events(for: .pulse)
        #expect(pulse.count == 1)
        #expect(pulse == [
            HapticPlayback.HapticEventSpec(
                kind: .continuous(duration: HapticPlayback.pulseSustainSeconds),
                intensity: HapticPlayback.maximumIntensity,
                sharpness: HapticPlayback.heavySharpness,
                relativeTime: 0
            ),
        ])
        #expect(HapticPlayback.pulseSustainSeconds > 0)
        #expect(HapticPlayback.pulseSustainSeconds < HapticPlayback.markerBuzzSeconds)
    }

    /// #1221: the ten-second marker keeps its tap-plus-buzz shape and its buzz
    /// length. Both events sit at the intensity ceiling, and the buzz is still
    /// longer than the every-second pulse.
    @Test func testTheMarkerStaysATapPlusBuzzAtFullStrength() {
        let marker = HapticPlayback.events(for: .marker)
        #expect(marker.count == 2)
        #expect(marker[0].kind == .transient)
        #expect(marker[0].relativeTime == 0)
        #expect(marker.contains { spec in
            if case .continuous(let duration) = spec.kind {
                return duration == HapticPlayback.markerBuzzSeconds && spec.relativeTime == 0
            }
            return false
        })
        #expect(marker.allSatisfy { $0.intensity == HapticPlayback.maximumIntensity })
        #expect(marker.allSatisfy { $0.sharpness == HapticPlayback.heavySharpness })
        #expect(marker != HapticPlayback.events(for: .pulse))
    }

    /// The end stays two beats at the same onsets. Each beat is a sustained
    /// heavy transient shorter than the gap, so the pair does not become one
    /// buzz or gain a third hit (#1221).
    @Test func testTheEndIsTwoFullStrengthBeatsThatDoNotMerge() {
        let end = HapticPlayback.events(for: .pronounced)
        #expect(end.count == 2)
        #expect(end[0].relativeTime == 0)
        #expect(end[1].relativeTime == HapticPlayback.endBeatGapSeconds)
        #expect(HapticPlayback.endBeatSeconds > 0)
        #expect(HapticPlayback.endBeatSeconds < HapticPlayback.endBeatGapSeconds)
        for beat in end {
            guard case .continuous(let duration) = beat.kind else {
                Issue.record("end beat should be a sustained transient")
                continue
            }
            #expect(duration == HapticPlayback.endBeatSeconds)
            #expect(beat.intensity == HapticPlayback.maximumIntensity)
            #expect(beat.sharpness == HapticPlayback.heavySharpness)
        }
        #expect(end != HapticPlayback.events(for: .marker))
        #expect(end != HapticPlayback.events(for: .pulse))
    }

    /// Every cue the player can fire is at the ceiling and inside the range
    /// Core Haptics will actually accept.
    @Test func testEveryCueIsFullStrengthAndInsideTheApiRange() {
        let firings: [HapticCueLogic.Firing] = [
            .secondPulse,
            .minuteMarker,
            .sessionEnd,
            .minuteBurst(taps: 1),
            .minuteBurst(taps: 5),
        ]
        for firing in firings {
            let events = HapticPlayback.events(for: firing)
            #expect(!events.isEmpty)
            for event in events {
                #expect(event.intensity == HapticPlayback.maximumIntensity)
                #expect(event.sharpness == HapticPlayback.heavySharpness)
                #expect((0...1).contains(event.intensity))
                #expect((0...1).contains(event.sharpness))
            }
        }
    }

    @Test func testFallbackUsesTheHeaviestImpactStyleExceptTheEnd() {
        #expect(HapticPlayback.fallback(for: .pulse) == .heavyImpact)
        #expect(HapticPlayback.fallback(for: .marker) == .heavyImpact)
        #expect(HapticPlayback.fallback(for: .burst) == .heavyImpact)
        #expect(HapticPlayback.fallback(for: .pronounced) == .successNotification)
        #expect(HapticPlayback.fallback(for: .pronounced) != HapticPlayback.fallback(for: .marker))
    }

    // MARK: - Minute burst (#1179)

    /// Taps stay transients at the tuned spacing so the count does not collapse
    /// into one rumble. Each tap is at the intensity ceiling (#1221).
    @Test func testTheBurstKeepsOneFullStrengthTapPerMinuteAtTheTunedSpacing() {
        let spacing = HapticCueLogic.minuteBurst.tapSpacingSeconds
        let burst = HapticPlayback.events(for: .minuteBurst(taps: 5))
        #expect(burst.count == 5)
        #expect(burst.allSatisfy { $0.kind == .transient })
        #expect(burst.allSatisfy { $0.intensity == HapticPlayback.maximumIntensity })
        #expect(burst.allSatisfy { $0.sharpness == HapticPlayback.heavySharpness })
        for (index, tap) in burst.enumerated() {
            #expect(abs(tap.relativeTime - Double(index) * spacing) < 1e-9)
        }
    }

    @Test func testTheFallbackBurstPlaysTheSameTapsAtTheSameSpacing() {
        let spacing = HapticCueLogic.minuteBurst.tapSpacingSeconds
        let steps = HapticPlayback.fallbackSteps(for: .minuteBurst(taps: 3))
        #expect(steps.map(\.feedback) == [.heavyImpact, .heavyImpact, .heavyImpact])
        #expect(steps.map(\.delay) == [0, spacing, 2 * spacing])
        #expect(HapticPlayback.fallbackSteps(for: .sessionEnd) == [
            HapticPlayback.FallbackStep(feedback: .successNotification, delay: 0),
        ])
    }

    /// Single cues play exactly their strength's shape, so the end pattern is
    /// unchanged in count and a short burst still differs from it.
    @Test func testSingleCuesKeepTheirShapeAndTheEndDiffersFromABurst() {
        #expect(HapticPlayback.events(for: .sessionEnd) == HapticPlayback.events(for: .pronounced))
        #expect(HapticPlayback.events(for: .minuteMarker) == HapticPlayback.events(for: .marker))
        #expect(HapticPlayback.events(for: .secondPulse) == HapticPlayback.events(for: .pulse))
        #expect(HapticPlayback.events(for: .minuteBurst(taps: 2)) != HapticPlayback.events(for: .pronounced))
        #expect(HapticPlayback.events(for: .minuteBurst(taps: 1)) != HapticPlayback.events(for: .marker))
        #expect(HapticPlayback.events(for: .minuteBurst(taps: 1)) != HapticPlayback.events(for: .pulse))
    }
}
