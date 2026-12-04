import SwiftUI
import StillPointShared

/// The Settings "SESSION SCREEN" card (#75): which optional components the session
/// screen shows. The countdown and the pause/end controls are not listed because
/// they cannot be hidden.
///
/// Like the keep-screen-on and hold-cluster preferences, these are local device
/// preferences, not account settings. They bind straight to `SessionScreenPrefsStore`,
/// so they stay enabled while an account write is in flight.
struct SettingsSessionScreenSection: View {
    @State private var displayMode = TimerDisplayModePrefs.load()
    @State private var choosingDisplayMode = false
    private var store: SessionScreenPreferenceStore { SessionScreenPreferenceStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: SPSpacing.s2) {
            Text("SESSION SCREEN")
                .font(SPFont.mono(11, weight: .medium))
                .foregroundStyle(Color(SPColor.fg4))
                .tracking(2)

            VStack(alignment: .leading, spacing: SPSpacing.s3) {
                Button { choosingDisplayMode = true } label: {
                    HStack {
                        Text("Timer display")
                        Spacer()
                        Text(displayMode.label).foregroundStyle(.secondary)
                        Image(systemName: "chevron.up.chevron.down").accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Timer display")
                .accessibilityValue(displayMode.label)
                .accessibilityIdentifier("settings.timerDisplayMode")
                .confirmationDialog("Timer display", isPresented: $choosingDisplayMode, titleVisibility: .visible) {
                    ForEach(TimerDisplayMode.allCases, id: \.self) { mode in
                        Button(mode.label) { displayMode = mode; TimerDisplayModePrefs.save(mode) }
                    }
                    Button("Cancel", role: .cancel) {}
                }
                Text(displayMode.detail).font(.caption).foregroundStyle(.secondary)
                Text("Saved on this device for your next sit. Minimal view always shows a number.")
                    .font(.caption).foregroundStyle(.secondary)
                toggle(
                    "Block grid",
                    detail: "The row of boxes that fills as the sit runs.",
                    isOn: binding(.blockGrid),
                    identifier: "settings.sessionScreen.blockGridToggle"
                )
                toggle(
                    "Progress bar",
                    detail: "The thin bar that fills across each minute.",
                    isOn: binding(.progressBar),
                    identifier: "settings.sessionScreen.progressBarToggle"
                )
                toggle(
                    "Mind state bar",
                    detail: "The timeline of your mind state across the sit.",
                    isOn: binding(.mindStateBar),
                    identifier: "settings.sessionScreen.mindStateBarToggle"
                )
                toggle(
                    "Status label",
                    detail: "The line under the grid that counts minutes or blocks.",
                    isOn: binding(.statusLabel),
                    identifier: "settings.sessionScreen.statusLabelToggle"
                )
            }
            .padding(SPSpacing.s3)
            .background(SPColor.surface1)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(SPColor.border1)
            )
        }
        .onAppear { displayMode = TimerDisplayModePrefs.load() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
            displayMode = TimerDisplayModePrefs.load()
        }
    }

    private func toggle(
        _ title: String,
        detail: String,
        isOn: Binding<Bool>,
        identifier: String
    ) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(SPFont.mono(13))
                    .foregroundStyle(Color(SPColor.fg))
                Text(detail)
                    .font(SPFont.serif(13, weight: .light))
                    .foregroundStyle(Color(SPColor.fg4))
            }
        }
        .tint(SPColor.green)
        .accessibilityIdentifier(identifier)
    }

    /// Reads through the shared store and writes only the toggled key, so a
    /// second Settings scene cannot be overwritten by a stale copy.
    private func binding(_ field: SessionScreenField) -> Binding<Bool> {
        Binding(
            get: {
                if field == .blockGrid && displayMode != .carrier && displayMode != .ambientFill { return displayMode != .number }
                return field.value(in: store.prefs)
            },
            set: { value in
                store.setValue(value, for: field)
                if field == .blockGrid && displayMode != .carrier && displayMode != .ambientFill {
                    displayMode = value ? (displayMode == .blocks ? .blocks : .numberBlocks) : .number
                    TimerDisplayModePrefs.save(displayMode)
                }
            }
        )
    }
}
