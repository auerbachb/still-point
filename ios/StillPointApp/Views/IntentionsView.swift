import SwiftUI
import StillPointShared

struct IntentionsView: View {
    let appVM: AppViewModel
    @State private var model: IntentionsViewModel
    private enum Field: Hashable { case title, details }
    @FocusState private var focusedField: Field?
    @State private var editingId: String?
    @State private var title = ""
    @State private var details = ""
    @Environment(\.dismiss) private var dismiss

    init(appVM: AppViewModel) {
        self.appVM = appVM
        _model = State(initialValue: IntentionsViewModel(appVM: appVM))
    }

    private var validDraft: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.utf16.count <= 80 && details.utf16.count <= 2000
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error = model.error {
                    Section { Text(error).foregroundStyle(.red).accessibilityIdentifier("intentions.error") }
                }
                editorSection
                if let state = model.state, model.isCurrent {
                    catalogSection(state)
                    IntentionReminderForm(model: model, state: state)
                    deliverySection(state)
                    notesSection(state)
                } else if model.busy { ProgressView("Loading intentions…") }
                else { Button("Retry loading intentions") { Task { await model.load() } } }
            }
            .navigationTitle("Intentions")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.disabled(model.busy)
                        .accessibilityIdentifier("intentions.close")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Hide keyboard") { focusedField = nil }
                        .accessibilityIdentifier("intentions.hideKeyboard")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .task { await model.load() }
            .onChange(of: appVM.authGeneration) { _, _ in dismiss() }
            .interactiveDismissDisabled(model.busy)
        }
    }

    private var editorSection: some View {
        Section(editingId == nil ? "Add an intention" : "Edit intention") {
            TextField("Intention title", text: $title, axis: .vertical)
                .focused($focusedField, equals: .title)
            .accessibilityIdentifier("intentions.title")
            TextField("Why it matters to you (optional)", text: $details, axis: .vertical)
                .lineLimit(3...8)
                .focused($focusedField, equals: .details)
            .accessibilityIdentifier("intentions.details")
            Text("Title: \(title.utf16.count)/80 · Details: \(details.utf16.count)/2_000")
                .font(.caption).foregroundStyle(.secondary)
            Button(editingId == nil ? "Save intention" : "Save changes") {
                Task {
                    if await model.save(id: editingId, title: title, details: details) {
                        editingId = nil; title = ""; details = ""
                    }
                }
            }
            .disabled(!validDraft || model.busy)
            .accessibilityIdentifier("intentions.save")
            if editingId != nil {
                Button("Cancel edit") { editingId = nil; title = ""; details = "" }.disabled(model.busy)
            }
        }
    }

    private func catalogSection(_ state: IntentionStateDTO) -> some View {
        Section("Your intentions") {
            if state.intentions.isEmpty { Text("What would you like your practice to support?").foregroundStyle(.secondary) }
            ForEach(state.intentions) { intention in
                VStack(alignment: .leading, spacing: 12) {
                    Text(intention.title).font(.headline)
                    if !intention.details.isEmpty { Text(intention.details) }
                    if intention.archived { Text("Archived").foregroundStyle(.secondary) }
                    else {
                        Button(state.selected?.id == intention.id ? "Shown on Home" : "Show on Home") {
                            Task { await model.select(intention.id) }
                        }
                        .disabled(model.busy || state.selected?.id == intention.id)
                        .accessibilityIdentifier("intentions.select.\(intention.id)")
                    }
                    HStack {
                        Button("Edit") { editingId = intention.id; title = intention.title; details = intention.details }
                        Spacer()
                        Button(intention.archived ? "Restore" : "Archive") { Task { await model.archive(intention) } }
                    }
                    .disabled(model.busy)
                }
                .buttonStyle(.borderless)
                .padding(.vertical, 8)
            }
            if state.selected != nil {
                Button("Clear Home intention") { Task { await model.select(nil) } }.disabled(model.busy)
            }
        }
    }

    private func deliverySection(_ state: IntentionStateDTO) -> some View {
        Section("Delivery channels") {
            Text(state.pushEnabled ? "Push is enabled for your account." : "Enable push in Settings to receive intention notifications.")
            Button("Notification settings") {
                dismiss()
                appVM.selectedTab = MainTab.settings.rawValue
            }
            if state.telegramConfigured {
                Text(state.telegramConnected ? "Telegram is connected." : "Connect your private Telegram chat, then turn reminders on.")
                if state.telegramConnected {
                    Button("Disconnect Telegram", role: .destructive) { Task { await model.disconnectTelegram() } }
                } else {
                    Button("Connect Telegram") { Task { await model.connectTelegram() } }
                    if let url = model.telegramURL {
                        Link("Open Telegram and start the bot", destination: url)
                        Text("This one-use link expires in ten minutes. Return here and refresh after connecting.").font(.caption)
                    }
                }
            } else { Text("Telegram is not available on this deployment.").foregroundStyle(.secondary) }
            Button("Refresh connection") { Task { await model.load() } }
        }
        .disabled(model.busy)
    }

    private func notesSection(_ state: IntentionStateDTO) -> some View {
        Section("Recent intention notes") {
            if state.notes.isEmpty { Text("Optional notes can be added before a sit.").foregroundStyle(.secondary) }
            ForEach(state.notes) { note in
                VStack(alignment: .leading, spacing: 8) {
                    if let intention = state.intentions.first(where: { $0.id == note.intentionId }) { Text(intention.title).font(.caption).foregroundStyle(.secondary) }
                    Text(note.body)
                }
            }
        }
    }

}

private struct IntentionReminderForm: View {
    let model: IntentionsViewModel
    let state: IntentionStateDTO
    @State private var prefs: IntentionPreferencesDTO

    init(model: IntentionsViewModel, state: IntentionStateDTO) {
        self.model = model; self.state = state
        _prefs = State(initialValue: state.preferences)
    }

    var body: some View {
        Section("Intention reminders") {
            Toggle("Remind me to practice", isOn: $prefs.remindersEnabled)
                .disabled(state.selected == nil || (!state.pushEnabled && !(state.telegramConnected && state.telegramConfigured)))
            Text("Hourly after each deadline until the stop hour, while its required standard sit is unfinished. Quiet hours and active sessions are respected.").font(.caption).foregroundStyle(.secondary)
            Picker("Morning deadline", selection: $prefs.morningHour) {
                ForEach(6..<24) { hour in Text(String(format: "%02d:00", hour)).tag(hour) }
            }
            Picker("Evening deadline", selection: $prefs.eveningHour) {
                ForEach(7..<24) { hour in Text(String(format: "%02d:00", hour)).tag(hour) }
            }
            Picker("Stop reminders at", selection: $prefs.stopHour) {
                ForEach(8...24, id: \.self) { hour in Text(hour == 24 ? "Midnight" : String(format: "%02d:00", hour)).tag(hour) }
            }
            TextField("Timezone", text: $prefs.tz).textInputAutocapitalization(.never).autocorrectionDisabled()
            Toggle("Include my latest note in reminders", isOn: $prefs.useNoteInReminders)
            Text("Off by default. Enabling this shares up to 140 characters of the selected intention’s latest note in push previews and your connected Telegram chat.").font(.caption).foregroundStyle(.secondary)
            Button("Save reminder settings") { Task { await model.savePreferences(prefs) } }
                .accessibilityIdentifier("intentions.saveReminders")
        }
        .disabled(model.busy)
        .onChange(of: state.preferences) { _, value in prefs = value }
    }
}
