import Foundation
import StillPointShared
import WatchKit

/// Plays the sit's haptic cues on the Taptic Engine.
///
/// The phone's tick is a synthesized tone from `AudioEngine`, which imports
/// UIKit and does not build for watchOS. The watch uses the shared haptic
/// schedule instead (`SessionTickLogic` with `hapticInterval` every second),
/// so the countdown ticks by feel. `WKInterfaceDevice.play` coalesces taps
/// that are a few dozen milliseconds apart, so a minute burst is one tap
/// rather than the phone's counted series.
enum WatchHaptics {
    /// Acknowledges an explicit new countdown, not a resumed or restored timer.
    static func started() {
        WKInterfaceDevice.current().play(.start)
    }

    static let prefs = AudioEngine.SoundPrefs(
        tick: false,
        chime: false,
        completion: false,
        voiceCountdown: false,
        haptics: true,
        hapticInterval: .everySecond
    )

    static func play(_ firing: HapticCueLogic.Firing) {
        let device = WKInterfaceDevice.current()
        switch firing.cue {
        case .secondPulse:
            device.play(.click)
        case .minuteMarker, .minuteBurst:
            device.play(.start)
        case .sessionEnd:
            device.play(.success)
        }
    }
}
