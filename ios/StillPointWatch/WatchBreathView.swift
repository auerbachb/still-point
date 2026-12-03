import StillPointShared
import SwiftUI
import WatchKit

/// Tap-to-breathe on the wrist (#427). The whole face is the tap target, so an
/// arm resting in the lap can count with the eyes closed: one tap per inhale or
/// exhale, a click on the Taptic Engine for each.
///
/// The run lives in `WatchSessionStore` and is written on every tap. Elapsed
/// time is read from the wall clock against the first tap
/// (`BreathCountingRun.elapsedSeconds`), so a lowered wrist, a suspended app or
/// a relaunch cannot drift the time or lose the count. The first tap starts the
/// same extended runtime session the countdown uses, which keeps the app
/// frontmost with the wrist down.
struct WatchBreathView: View {
    @ObservedObject var store: WatchSessionStore
    var onDismiss: () -> Void

    @State private var runtime = WatchRuntimeSession()

    private var run: BreathCountingRun {
        store.breathRun ?? BreathCountingRun()
    }

    var body: some View {
        ZStack {
            // Full-face tap target. No aiming needed: any tap that is not on
            // End counts.
            Color.black
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { recordTap() }
                .accessibilityElement()
                .accessibilityLabel("Breath tap area")
                .accessibilityHint("Tap once for each inhale and each exhale")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { recordTap() }
                .accessibilityIdentifier("watch.breath.tapArea")

            VStack(spacing: 4) {
                VStack(spacing: 2) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let elapsed = run.elapsedSeconds(now: context.date)
                        Text(BreathCounting.elapsedDisplay(elapsed))
                            .font(.system(size: 40, weight: .light, design: .rounded))
                            .monospacedDigit()
                            .minimumScaleFactor(0.6)
                            .accessibilityIdentifier("watch.breath.elapsed")
                            .accessibilityLabel("Elapsed time")
                            .accessibilityValue(FocusActivity.spokenDuration(elapsed))
                    }

                    Text(phaseLabel)
                        .font(.system(size: 20, weight: .ultraLight, design: .monospaced))
                        .tracking(3)
                        .foregroundStyle(phaseColor)
                        .animation(.easeInOut(duration: 0.2), value: run.tapCount)
                        .accessibilityIdentifier("watch.breath.phase")

                    Text(countLabel)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("watch.breath.count")
                }
                // Taps on the labels fall through to the tap target.
                .allowsHitTesting(false)

                Spacer(minLength: 4)
                    .allowsHitTesting(false)

                Button { end() } label: {
                    Text("End")
                        .frame(width: 72)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .accessibilityIdentifier("watch.breath.end")
                .accessibilityLabel("End breath counting session")
            }
        }
        .navigationTitle("Breath")
        .navigationBarBackButtonHidden(true)
        .onAppear {
            // Reopened mid-count: keep the app awake again.
            if run.hasStarted {
                runtime.start()
            }
        }
    }

    private var phaseLabel: String {
        guard run.hasStarted else { return "tap to begin" }
        return run.phase == .inhale ? "in" : "out"
    }

    private var phaseColor: Color {
        guard run.hasStarted else { return .secondary }
        return run.phase == .inhale ? .green : .primary
    }

    private var countLabel: String {
        let count = run.breathCount
        guard count > 0 else { return "tap each inhale and exhale" }
        return "\(count) breath\(count == 1 ? "" : "s")"
    }

    private func recordTap() {
        let wasStarted = run.hasStarted
        store.recordBreathTap()
        WKInterfaceDevice.current().play(.click)
        if !wasStarted {
            runtime.start()
        }
    }

    private func end() {
        runtime.stop()
        if store.endBreath() != nil {
            WKInterfaceDevice.current().play(.success)
        }
        onDismiss()
    }
}

/// The watch's own log of finished sits, newest first. Nothing here is
/// uploaded: the watch does not sync to the iPhone account yet.
struct WatchHistoryView: View {
    @ObservedObject var store: WatchSessionStore

    var body: some View {
        let rows = Array(store.progress.sessions.reversed())
        Group {
            if rows.isEmpty {
                Text("No sits saved on this watch yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("watch.history.empty")
            } else {
                List(rows) { session in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.title(for: session))
                        Text("\(session.sessionDate) · \(FocusActivity.countdownDisplay(session.durationSeconds))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("watch.history.row")
                }
            }
        }
        .navigationTitle("History")
    }

    static func title(for session: WatchSavedSession) -> String {
        if session.kind == WatchSessionStore.breathKind {
            // "Breath 12b", as the iPhone's History labels a counted breath sit.
            guard let count = session.breathCount, count > 0 else { return "Breath" }
            return HistorySessionLabel.label(
                sessionType: .breath,
                combined: nil,
                breathCount: count,
                focusCategory: nil,
                indexInDay: 1
            )
        }
        return WatchSessionKind(rawValue: session.kind)?.title ?? session.kind
    }
}
