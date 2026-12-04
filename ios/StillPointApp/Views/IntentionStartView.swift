import SwiftUI
import StillPointShared

struct IntentionStartView: View {
    let appVM: AppViewModel
    let request: IntentionStartRequest
    @FocusState private var noteFocused: Bool
    @State private var selected: IntentionDTO?
    @State private var useNoteInReminders = false
    @State private var note = ""
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SPSpacing.s4) {
                    if loading {
                        ProgressView("A moment for your intention…")
                    } else {
                        if let selected {
                            Text(selected.title).font(SPFont.serifItalic(26, weight: .light))
                                .accessibilityAddTraits(.isHeader)
                            Text(selected.details.isEmpty ? "Take a moment to remember why this practice matters to you." : selected.details)
                            Text("Add an intention note (optional)").font(.headline)
                            TextEditor(text: $note).focused($noteFocused).frame(minHeight: 120)
                                .padding(8).overlay(RoundedRectangle(cornerRadius: 8).stroke(SPColor.border1))
                                .accessibilityIdentifier("intentionStart.note")
                                .accessibilityLabel("Add an intention note (optional)")
                                .disabled(saving)
                            if note.utf16.count > 2000 { Text("Use 2,000 characters or fewer.").foregroundStyle(.red) }
                            if useNoteInReminders {
                                Text("You opted to include your latest note in reminders. You can change this in Intentions.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("intentionStart.error") }
                        Button(saving ? "Saving…" : note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Begin sit" : "Save note and begin") {
                            Task { await saveAndBegin() }
                        }
                        .disabled(saving || note.utf16.count > 2000)
                        .accessibilityIdentifier("intentionStart.begin")
                        if !note.isEmpty {
                            Button("Begin without saving note") { appVM.finishIntentionStart(request) }
                                .disabled(saving)
                                .accessibilityIdentifier("intentionStart.skipNote")
                        }
                    }
                }
                .padding(SPSpacing.s4)
            }
            .stillPointBackground()
            .navigationTitle("Before your sit")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { appVM.intentionStartRequest = nil }.disabled(saving)
                        .accessibilityIdentifier("intentionStart.back")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Hide keyboard") { noteFocused = false }
                        .accessibilityIdentifier("intentionStart.hideKeyboard")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(saving)
            .task { await load() }
        }
    }

    private func load() async {
        do {
            let active = try await APIClient.shared.getActiveIntention(ownerId: request.ownerId)
            guard !Task.isCancelled, appVM.isCurrentIntentionStart(request) else { return }
            if active.selected == nil { appVM.finishIntentionStart(request); return }
            selected = active.selected
            useNoteInReminders = active.useNoteInReminders
            loading = false
        } catch {
            guard !Task.isCancelled else { return }
            guard appVM.isCurrentIntentionStart(request) else {
                if appVM.intentionStartRequest?.id == request.id { appVM.intentionStartRequest = nil }
                return
            }
            self.error = "Could not load your intention. You can still begin your sit."
            loading = false
        }
    }

    private func saveAndBegin() async {
        guard appVM.isCurrentIntentionStart(request), !saving else { return }
        let body = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let selected, !body.isEmpty else { appVM.finishIntentionStart(request); return }
        saving = true; error = nil
        defer { saving = false }
        do {
            try await APIClient.shared.saveIntentionNote(intentionId: selected.id, body: body, ownerId: request.ownerId)
            guard !Task.isCancelled else { return }
            appVM.finishIntentionStart(request)
        } catch {
            guard !Task.isCancelled, appVM.isCurrentIntentionStart(request) else { return }
            self.error = "This note was not saved. Retry, or begin without saving it."
        }
    }
}
