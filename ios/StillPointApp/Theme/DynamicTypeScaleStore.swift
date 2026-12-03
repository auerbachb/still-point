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
/// frame. `DynamicTypeBridge` copies SwiftUI's `dynamicTypeSize` on appear and
/// whenever it changes, so a preview or a test that sets the environment is not
/// stuck on the system size. That copy happens outside `body`: writing the store
/// while a view is evaluating is a state change during a view update.
@Observable
final class DynamicTypeScaleStore {
    static let shared = DynamicTypeScaleStore()

    /// Bumped only when the category changes. `category` reads it, and that read
    /// is what puts the calling view on the observation graph.
    private var revision = 0

    /// The value itself is not observed. `apply` compares against this, so the
    /// caller does not subscribe to the store it is about to write.
    @ObservationIgnored private var storedCategory: DynamicTypeCategory = .large

    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        storedCategory = DynamicTypeCategory(UIApplication.shared.preferredContentSizeCategory)
        observer = NotificationCenter.default.addObserver(
            forName: UIContentSizeCategory.didChangeNotification,
            object: nil,
            queue: .main
        ) { notification in
            DynamicTypeScaleStore.shared.apply(DynamicTypeCategory(notification))
        }
    }

    var category: DynamicTypeCategory {
        _ = revision
        return storedCategory
    }

    /// No-ops when the category is already current. Does not read `category`,
    /// so the call does not subscribe the caller to this store.
    func apply(_ category: DynamicTypeCategory) {
        guard category != storedCategory else { return }
        storedCategory = category
        revision &+= 1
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

/// Copies `dynamicTypeSize` into `DynamicTypeScaleStore` after the view appears
/// and whenever the environment changes. The first frame uses the system
/// content-size category the store read at init.
private struct DynamicTypeBridge: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content
            .onAppear {
                DynamicTypeScaleStore.shared.apply(DynamicTypeCategory(dynamicTypeSize))
            }
            .onChange(of: dynamicTypeSize) { _, newValue in
                DynamicTypeScaleStore.shared.apply(DynamicTypeCategory(newValue))
            }
    }
}

extension View {
    func trackDynamicType() -> some View {
        modifier(DynamicTypeBridge())
    }
}

/// #1254: a label with trailing content. Sits on one line while both fit at
/// their ideal width, and stacks the label above the trailing content once they
/// do not (accessibility text sizes), so a label never splits across lines
/// beside a control.
struct ReflowRow<Label: View, Trailing: View>: View {
    var spacing: CGFloat = SPSpacing.s2
    @ViewBuilder var label: () -> Label
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: spacing) {
                label()
                Spacer(minLength: spacing)
                trailing()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: SPSpacing.s1) {
                label()
                trailing()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
