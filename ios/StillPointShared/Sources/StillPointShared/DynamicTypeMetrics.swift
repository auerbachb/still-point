import Foundation

/// #1206: how a fixed design size grows with the system text size.
///
/// `SPFont` used to pass a point size straight to `Font.system(size:)`, which
/// ignores Dynamic Type. These factors follow the system **body** curve, where
/// Large is 17pt, so a size chosen at the default text size stays exactly that
/// size and every other category is `base * (body / 17)`.
///
/// Body text, labels, buttons, and settings rows follow that curve through
/// xxxLarge (23pt body, 1.35×) and hold there for the five accessibility sizes.
/// The screens are laid out for fixed sizes: in the Simulator on a 390pt phone
/// xxxLarge wraps cleanly, while the first accessibility size already breaks
/// "Username" across two lines in Settings and the largest one squeezes the
/// session controls into a strip. Raise `textMaxScale` once those rows reflow.
///
/// Sizes of 64pt and up — the session countdown is 80, the home day number is
/// 100 — stop at 1.25×, so the countdown is at most 100pt.
public enum DynamicTypeMetrics {
    /// Large, the size iOS uses when the reader has not changed the setting.
    public static let largeBodyPointSize: Double = 17

    /// Design sizes at or above this use `displayMaxScale` instead of the full curve.
    public static let displayPointSizeThreshold: Double = 64

    /// Cap for the countdown and the other display sizes. 80 × 1.25 = 100.
    public static let displayMaxScale: Double = 1.25

    /// Cap for everything below `displayPointSizeThreshold`: the xxxLarge
    /// factor, the largest size the current layouts hold without clipping.
    public static let textMaxScale: Double = 23.0 / 17.0

    public static func bodyPointSize(for category: DynamicTypeCategory) -> Double {
        switch category {
        case .xSmall: 14
        case .small: 15
        case .medium: 16
        case .large: 17
        case .xLarge: 19
        case .xxLarge: 21
        case .xxxLarge: 23
        case .accessibility1: 28
        case .accessibility2: 33
        case .accessibility3: 40
        case .accessibility4: 47
        case .accessibility5: 53
        }
    }

    /// `textMaxScale` for body, labels, buttons, and settings rows.
    /// `displayMaxScale` for a design size of `displayPointSizeThreshold` or more.
    public static func defaultMaxScale(forBase base: Double) -> Double? {
        base >= displayPointSizeThreshold ? displayMaxScale : textMaxScale
    }

    /// `base` at `.large`. Smaller categories shrink, larger ones grow, and
    /// `maxScale` is a ceiling on the multiplier (1.25 means "at most 25% larger
    /// than the design size", never a floor).
    public static func scaledPointSize(
        base: Double,
        category: DynamicTypeCategory,
        maxScale: Double?
    ) -> Double {
        let factor = bodyPointSize(for: category) / largeBodyPointSize
        let applied = maxScale.map { min(factor, $0) } ?? factor
        return base * applied
    }
}

/// The twelve Dynamic Type steps, in the same order as SwiftUI's `DynamicTypeSize`.
public enum DynamicTypeCategory: Equatable, Sendable, CaseIterable {
    case xSmall
    case small
    case medium
    case large
    case xLarge
    case xxLarge
    case xxxLarge
    case accessibility1
    case accessibility2
    case accessibility3
    case accessibility4
    case accessibility5
}
