import Foundation
import StillPointShared

/// A sit the watch can start.
///
/// Morning and afternoon are the two standard tracks: primary, then second.
/// The iPhone calls the later period Evening (`SessionPeriod.pm`); this screen
/// says Afternoon, which is the same sit. Quick and focus use the shared
/// duration functions. Breath counting is open-ended (`duration` 0) and has
/// no countdown, so it is not one of these kinds: it has its own screen
/// (`WatchBreathView`, #427).
enum WatchSessionKind: String, CaseIterable, Identifiable {
    case morning
    case afternoon
    case quick
    case focus

    var id: String { rawValue }

    var title: String {
        switch self {
        case .morning: return "Morning"
        case .afternoon: return "Afternoon"
        case .quick: return "Quick minute"
        case .focus: return "Focus"
        }
    }

    var sessionType: SessionType {
        switch self {
        case .morning, .afternoon: return .standard
        case .quick: return .quick
        case .focus: return .focus
        }
    }

    /// Afternoon is the second track. Every other sit is the primary track,
    /// matching `AppViewModel.beginSession`'s default.
    var track: Track {
        self == .afternoon ? .second : .primary
    }
}
