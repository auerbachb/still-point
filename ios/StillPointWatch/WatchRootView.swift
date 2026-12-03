import StillPointShared
import SwiftUI

struct WatchRootView: View {
    @StateObject private var store = WatchSessionStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var active: WatchSessionKind?
    @State private var breathOpen = false
    @State private var didRestore = false

    var body: some View {
        NavigationStack {
            Group {
                if let active {
                    WatchCountdownView(kind: active, store: store) {
                        self.active = nil
                    }
                } else if breathOpen {
                    WatchBreathView(store: store) {
                        breathOpen = false
                    }
                } else {
                    sessionList
                }
            }
        }
        .onAppear {
            // A sit that was still going when the app closed opens back on its clock.
            guard !didRestore else { return }
            didRestore = true
            active = store.activeKind
            // A breath count still open reopens on its count (#427).
            breathOpen = active == nil && store.breathRun != nil
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            store.refreshPracticeDayIfNeeded()
        }
    }

    private var sessionList: some View {
        List {
            ForEach(WatchSessionKind.allCases) { kind in
                Button {
                    store.begin(kind)
                    active = kind
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title)
                        Text(store.lengthLabel(for: kind))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("watch.start.\(kind.rawValue)")
                .accessibilityLabel("\(kind.title), \(FocusActivity.spokenDuration(store.duration(for: kind)))")
            }
            // Open-ended: counts up from the first tap, so no length is shown.
            Button {
                store.beginBreath()
                breathOpen = true
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Breath counting")
                    Text("Tap each breath")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("watch.start.breath")
            NavigationLink("History") {
                WatchHistoryView(store: store)
            }
            .accessibilityIdentifier("watch.history")
        }
        .navigationTitle("Still Point")
    }
}

private struct WatchCountdownView: View {
    let kind: WatchSessionKind
    @ObservedObject var store: WatchSessionStore
    var onDismiss: () -> Void

    @StateObject private var model: WatchCountdownModel

    init(kind: WatchSessionKind, store: WatchSessionStore, onDismiss: @escaping () -> Void) {
        self.kind = kind
        self.store = store
        self.onDismiss = onDismiss
        let startedAt = store.activeStartedAt ?? Date()
        _model = StateObject(
            wrappedValue: WatchCountdownModel(
                startedAt: startedAt,
                totalSeconds: store.goalSeconds(for: kind)
            )
        )
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(kind.title)
                .font(.headline)
            Text(FocusActivity.countdownDisplay(model.remaining))
                .font(.system(size: 44, weight: .light, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .accessibilityIdentifier("watch.countdown")
                .accessibilityLabel("Time remaining")
                .accessibilityValue(FocusActivity.spokenDuration(model.remaining))
                .accessibilityAddTraits(.updatesFrequently)
            if model.finished {
                Button("Save") {
                    model.stop()
                    store.saveCompleted(kind, startedAt: model.startedAt)
                    onDismiss()
                }
                .accessibilityIdentifier("watch.save")
            } else {
                Button("Cancel") {
                    model.stop()
                    store.cancel()
                    onDismiss()
                }
                .accessibilityIdentifier("watch.cancel")
            }
        }
        .navigationTitle(kind.title)
        .onAppear { model.start() }
    }
}
