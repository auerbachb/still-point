import Foundation

/// How a solo sit should vibrate while session audio is allowed to play (#794).
///
/// `UIImpactFeedbackGenerator` stays quiet once `AVAudioEngine` is running.
/// A normal sit starts that engine because the minute bell and the end sound
/// default to on, so the haptics toggle felt dead. Core Haptics with
/// haptics-only playback is the player that can run beside that engine.
/// UIKit feedback remains the fallback when the hardware has no Core Haptics.
///
/// #1221: every event is played at the strongest output those APIs accept.
/// Core Haptics clamps intensity to `0...1`, and `1` is no attenuation — the
/// maximum output of the system. Sharpness `0` is the round, heavy end of the
/// timbre axis (a `1` is a crisp tick). The cue times and the number of hits
/// stay as they were. The one shape change is the every-second pulse, which
/// was a weak transient and is now a single sustained heavy transient, and the
/// end's two taps, which were sharp clicks and are now two short heavy buzzes
/// at the same onsets. Nothing gains an extra hit.
public enum HapticPlayback {

    /// Core Haptics intensity ceiling. Values above this are clamped by the system.
    public static let maximumIntensity: Float = 1

    /// Sharpness `0` is the heaviest timbre at a given intensity. `1` is a light tick.
    public static let heavySharpness: Float = 0

    /// `UIImpactFeedbackGenerator.impactOccurred(intensity:)` clamps to `0...1`.
    /// `1` is the full strength of the generator's style.
    public static let maximumImpactIntensity: Double = 1

    /// One Core Haptics event, free of CoreHaptics so `swift test` can hold it.
    public struct HapticEventSpec: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// A single tap (`.hapticTransient`).
            case transient
            /// A sustained buzz (`.hapticContinuous`) lasting `duration` seconds.
            case continuous(duration: TimeInterval)
        }

        public let kind: Kind
        public let intensity: Float
        public let sharpness: Float
        public let relativeTime: TimeInterval

        public init(
            kind: Kind = .transient,
            intensity: Float,
            sharpness: Float,
            relativeTime: TimeInterval
        ) {
            self.kind = kind
            self.intensity = intensity
            self.sharpness = sharpness
            self.relativeTime = relativeTime
        }
    }

    /// The UIKit generator the fallback path plays for each strength.
    ///
    /// `.heavy` is the strongest `UIImpactFeedbackGenerator.FeedbackStyle`.
    /// The end stays a success notification: that generator has no intensity
    /// knob, and `.error` would add a third pulse.
    public enum FallbackFeedback: Equatable, Sendable {
        case heavyImpact
        case successNotification
    }

    /// True when the sit should use the player that coexists with session audio.
    public static func prefersCoreHaptics(hardwareSupportsCoreHaptics: Bool) -> Bool {
        hardwareSupportsCoreHaptics
    }

    /// #1175 / #1221: one sustained heavy transient each second, a full-strength
    /// tap plus buzz on each ten-second mark, two short heavy buzzes at the end.
    /// #1179: one heavy tap per minute-burst count — the whole burst is
    /// `events(for: Firing)`. The shapes differ so they can be told apart with
    /// eyes closed. Every event uses `maximumIntensity` and `heavySharpness`.
    public static func events(for intensity: HapticCueLogic.Intensity) -> [HapticEventSpec] {
        switch intensity {
        case .pulse:
            return [sustainedHeavyTransient(at: 0, duration: pulseSustainSeconds)]
        case .marker:
            return [
                heavyTransient(at: 0),
                sustainedHeavyTransient(at: 0, duration: markerBuzzSeconds),
            ]
        case .burst:
            return [heavyTransient(at: 0)]
        case .pronounced:
            return [
                sustainedHeavyTransient(at: 0, duration: endBeatSeconds),
                sustainedHeavyTransient(at: endBeatGapSeconds, duration: endBeatSeconds),
            ]
        }
    }

    /// #1179: the pattern one firing plays. A minute burst is `taps` heavy
    /// taps, `HapticCueLogic.minuteBurst.tapSpacingSeconds` apart; every other
    /// cue plays its strength's shape once.
    public static func events(for firing: HapticCueLogic.Firing) -> [HapticEventSpec] {
        guard firing.cue == .minuteBurst else {
            return events(for: HapticCueLogic.intensity(for: firing.cue))
        }
        return burstOffsets(taps: firing.taps).map(heavyTransient(at:))
    }

    /// The UIKit fallback for hardware without Core Haptics.
    ///
    /// Pulse, marker, and burst all use `.heavy` — there is no stronger impact
    /// style. They still differ on the Core Haptics path, which is what plays
    /// on an iPhone. The end keeps the success notification so its fallback
    /// stays a different pattern.
    public static func fallback(for intensity: HapticCueLogic.Intensity) -> FallbackFeedback {
        switch intensity {
        case .pulse, .marker, .burst:
            return .heavyImpact
        case .pronounced:
            return .successNotification
        }
    }

    /// One fallback generator fire, `delay` seconds after the cue starts.
    public struct FallbackStep: Equatable, Sendable {
        public let feedback: FallbackFeedback
        public let delay: TimeInterval

        public init(feedback: FallbackFeedback, delay: TimeInterval) {
            self.feedback = feedback
            self.delay = delay
        }
    }

    /// #1179: the UIKit fallback for one firing — the burst's taps at the same
    /// spacing as its Core Haptics pattern, every other cue one fire now.
    public static func fallbackSteps(for firing: HapticCueLogic.Firing) -> [FallbackStep] {
        let feedback = fallback(for: HapticCueLogic.intensity(for: firing.cue))
        guard firing.cue == .minuteBurst else {
            return [FallbackStep(feedback: feedback, delay: 0)]
        }
        return burstOffsets(taps: firing.taps).map { FallbackStep(feedback: feedback, delay: $0) }
    }

    /// How long the every-second pulse holds the actuator. Long enough to
    /// leave a transient's single cycle, shorter than the ten-second buzz, and
    /// still one hit per second rather than a drone.
    static let pulseSustainSeconds: TimeInterval = 0.12

    /// The ten-second marker's buzz. Unchanged length from before #1221; only
    /// its intensity and sharpness moved to the ceiling.
    static let markerBuzzSeconds: TimeInterval = 0.18

    /// Gap between the end's two beats. Same onset spacing as the old pair of taps.
    static let endBeatGapSeconds: TimeInterval = 0.14

    /// Each end beat. Shorter than `endBeatGapSeconds`, so the two beats do not merge.
    static let endBeatSeconds: TimeInterval = 0.08

    /// Onset of each burst tap, from the one tunable constant.
    private static func burstOffsets(taps: Int) -> [TimeInterval] {
        let spacing = HapticCueLogic.minuteBurst.tapSpacingSeconds
        return (0..<max(1, taps)).map { Double($0) * spacing }
    }

    /// A full-intensity heavy click. Burst taps stay transients so a 0.12s
    /// spacing still reads as separate taps rather than one rumble.
    private static func heavyTransient(at relativeTime: TimeInterval) -> HapticEventSpec {
        HapticEventSpec(
            intensity: maximumIntensity,
            sharpness: heavySharpness,
            relativeTime: relativeTime
        )
    }

    /// A weak transient replaced by one short continuous event at the API ceiling.
    private static func sustainedHeavyTransient(
        at relativeTime: TimeInterval,
        duration: TimeInterval
    ) -> HapticEventSpec {
        HapticEventSpec(
            kind: .continuous(duration: duration),
            intensity: maximumIntensity,
            sharpness: heavySharpness,
            relativeTime: relativeTime
        )
    }
}
