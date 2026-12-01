import Observation
import SwiftUI
import StillPointShared
import UIKit

/// #1206: the process-wide text size `SPFont` reads while a view body is running.
///
/// `Font.system(size:)` does not subscribe to Dynamic Type, and a `UIFont` scaled
/// once is a snapshot. Views already re-render when they read a shared
/// `@Observable` during `body` (the same arrangement as `WakeLockPreferenceStore`),
/// so each `SPFont` call reads `category` and SwiftUI invalidates that view when
/// the size changes.
///
/// The store is filled from the system content-size category before the first
/// frame, and `DynamicTypeBridge` copies SwiftUI's `dynamicTypeSize` on top of
/// that so a preview or a test that sets the environment is not stuck on Large.
@Observable
final class DynamicTypeScaleStore {
    static let shared = DynamicTypeScaleStore()

    /// Read by `scaledPointSize`. That read is what puts the calling view on the
    /// observation graph.
    private(set) var category: DynamicTypeCategory = .large

    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        category = DynamicTypeCategory(UIApplication.shared.preferredContentSizeCategory)
        observer = NotificationCenter.default.addObserver(
            forName: UIContentSizeCategory.didChangeNotification,
            object: nil,
            queue: .main
        ) { notification in
            DynamicTypeScaleStore.shared.apply(DynamicTypeCategory(notification))
        }
    }

    /// No-ops when the category is already current, so a view body can call this
    /// on every pass without publishing a change.
    func apply(_ category: DynamicTypeCategory) {
        guard category != self.category else { return }
        self.category = category
    }

    func scaledPointSize(_ base: CGFloat) -> CGFloat {
        let category = category
        return CGFloat(DynamicTypeMetrics.scaledPointSize(
            base: Double(base),
            category: category,
            maxScale: DynamicTypeMetrics.defaultMaxScale(forBase: Double(base))
        ))
    }
}

extension DynamicTypeCategory {
    init(_ size: DynamicTypeSize) {
        switch size {
        case .xSmall: self = .xSmall
        case .small: self = .small
        case .medium: self = .medium
        case .large: self = .large
        case .xLarge: self = .xLarge
        case .xxLarge: self = .xxLarge
        case .xxxLarge: self = .xxxLarge
        case .accessibility1: self = .accessibility1
        case .accessibility2: self = .accessibility2
        case .accessibility3: self = .accessibility3
        case .accessibility4: self = .accessibility4
        case .accessibility5: self = .accessibility5
        @unknown default: self = .large
        }
    }

    init(_ category: UIContentSizeCategory) {
        if category == .extraSmall { self = .xSmall }
        else if category == .small { self = .small }
        else if category == .medium { self = .medium }
        else if category == .large { self = .large }
        else if category == .extraLarge { self = .xLarge }
        else if category == .extraExtraLarge { self = .xxLarge }
        else if category == .extraExtraExtraLarge { self = .xxxLarge }
        else if category == .accessibilityMedium { self = .accessibility1 }
        else if category == .accessibilityLarge { self = .accessibility2 }
        else if category == .accessibilityExtraLarge { self = .accessibility3 }
        else if category == .accessibilityExtraExtraLarge { self = .accessibility4 }
        else if category == .accessibilityExtraExtraExtraLarge { self = .accessibility5 }
        else { self = .large }
    }

    init(_ notification: Notification) {
        let category = notification.userInfo?[UIContentSizeCategory.newValueUserInfoKey] as? UIContentSizeCategory
        self.init(category ?? UIApplication.shared.preferredContentSizeCategory)
    }
}

/// Copies `dynamicTypeSize` into `DynamicTypeScaleStore` before the child body
/// runs, so the first frame is already at the reader's size.
private struct DynamicTypeBridge: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        let _ = DynamicTypeScaleStore.shared.apply(DynamicTypeCategory(dynamicTypeSize))
        content
    }
}

extension View {
    func trackDynamicType() -> some View {
        modifier(DynamicTypeBridge())
    }
}
