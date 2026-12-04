import SwiftUI
import StillPointShared

struct JournalInsightsEntry: View {
    let appVM: AppViewModel
    let thoughts: [ThoughtDTO]
    @State private var model: JournalInsightsViewModel
    @State private var shown = false

    init(appVM: AppViewModel, thoughts: [ThoughtDTO]) {
        self.appVM = appVM; self.thoughts = thoughts
        _model = State(initialValue: JournalInsightsViewModel(appVM: appVM))
    }
    var body: some View {
        VStack {
            if model.status?.configured == true, model.status?.provider != nil, !thoughts.isEmpty {
                Button("Explore journal themes") { shown = true }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("journalInsights.open")
            }
        }
        .task(id: thoughts.isEmpty) { if !thoughts.isEmpty { await model.loadStatus() } }
        .sheet(isPresented: $shown, onDismiss: { model.clear() }) {
            JournalInsightsView(model: model, thoughts: thoughts)
        }
        .onChange(of: appVM.authGeneration) { _, _ in shown = false; model.clear() }
        .onChange(of: appVM.selectedTab) { _, tab in
            if tab != MainTab.journal.rawValue { shown = false; model.clear() }
        }
    }
}

private struct JournalInsightsView: View {
    let model: JournalInsightsViewModel
    let thoughts: [ThoughtDTO]
    @State private var selected: Set<String> = []
    @State private var consent = false
    @State private var expandedSources: Set<Int> = []
    @State private var requestTask: Task<Void, Never>?
    @AccessibilityFocusState private var focusResult: Bool
    @Environment(\.dismiss) private var dismiss
    private var notes: [ThoughtDTO] { thoughts.filter { selected.contains($0.id) } }
    private var characters: Int { notes.reduce(0) { $0 + $1.text.utf16.count } }
    private var valid: Bool { !notes.isEmpty && notes.count <= 30 && characters <= 16_000 && notes.allSatisfy { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    private var providerLabel: String { model.status?.providerLabel ?? "the configured provider" }
    private var canAnalyze: Bool { model.status?.configured == true && valid && consent && !model.busy && (model.status?.remaining ?? 0) > 0 && model.status?.provider != nil }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    privacySection
                    selectionSection
                    actionsSection
                    if let result = model.result { reflectionSections(result) }
                }
                .onChange(of: model.result != nil) { _, present in
                    expandedSources = []
                    if present { proxy.scrollTo("reflection", anchor: .top); focusResult = true }
                }
            }
            .navigationTitle("Journal reflection")
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Close") { requestTask?.cancel(); model.clear(); dismiss() }
                    .accessibilityIdentifier("journalInsights.close")
            } }
            .task { await model.loadStatus() }
            .onChange(of: model.status?.provider) { _, _ in consent = false }
            .onDisappear { requestTask?.cancel(); model.clear() }
        }
    }

    private var privacySection: some View {
        Section("Reflect on selected notes") {
            Text("Choose the notes you want to share with \(providerLabel). Selected text, entry types and practice-day numbers go to the provider; account details are excluded.")
            if let provider = model.status?.provider {
                Link("Provider data-use terms apply", destination: URL(string: provider == .gemini ? "https://ai.google.dev/gemini-api/terms" : "https://platform.openai.com/docs/guides/your-data")!)
            } else { Text("Reflections are not available right now.").foregroundStyle(.secondary) }
            Text("Select up to 30 notes and 16,000 characters. Reflections appear temporarily here and are not saved by Still Point.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var selectionSection: some View {
        Section("Notes to include") {
            ForEach(thoughts, id: \.id) { note in
                Toggle(isOn: Binding(get: { selected.contains(note.id) }, set: { included in
                    if included { selected.insert(note.id) } else { selected.remove(note.id) }
                    consent = false; model.clear()
                })) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Day \(note.dayNumber) · \(note.timeInSession == -1 ? "completion note" : "thought")").font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: note.text)
                    }
                }
                .disabled(model.busy || (!selected.contains(note.id) && selected.count >= 30))
                .accessibilityIdentifier("journalInsights.select.\(note.id)")
            }
            Text("\(notes.count) selected · \(characters) / 16,000 characters").font(.caption)
        }
    }

    private var actionsSection: some View {
        Section {
            if model.busy && !model.analyzing { ProgressView("Checking availability…") }
            Toggle("Send \(notes.count) selected \(notes.count == 1 ? "note" : "notes") to \(providerLabel) for this reflection", isOn: $consent)
                .disabled(model.busy || !valid || model.status?.provider == nil)
                .accessibilityIdentifier("journalInsights.consent")
            if let status = model.status, status.configured, let remaining = status.remaining {
                Text("\(remaining) of 3 requests left today. Resets \(resetLabel(status.resetAt)). Failed provider attempts count too.").font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("journalInsights.remaining")
            }
            if let error = model.error {
                Text(verbatim: error).foregroundStyle(SPColor.danger)
                    .accessibilityIdentifier("journalInsights.error")
            }
            Button(model.analyzing ? "Reflecting…" : "Create reflection") {
                guard canAnalyze, let provider = model.status?.provider else { return }
                let snapshot = notes
                consent = false
                requestTask = Task { await model.generate(notes: snapshot, provider: provider) }
            }
            .disabled(!canAnalyze)
            .accessibilityIdentifier("journalInsights.create")
            Button("Refresh availability") { consent = false; Task { await model.loadStatus() } }.disabled(model.busy)
        }
    }

    @ViewBuilder
    private func reflectionSections(_ result: JournalInsightResponseDTO) -> some View {
        Section {
            Text("Your journal reflection").font(.headline)
                .id("reflection")
                .accessibilityIdentifier("journalInsights.result")
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($focusResult)
            Text("AI reflections may be mistaken. Compare them with your notes.").font(.caption).foregroundStyle(.secondary)
            Text(verbatim: result.insight.summary)
        }
        ForEach(Array(result.insight.themes.enumerated()), id: \.offset) { index, theme in
            Section {
                Text(verbatim: theme.observation)
                Button {
                    if expandedSources.contains(index) { expandedSources.remove(index) }
                    else { expandedSources.insert(index) }
                } label: {
                    HStack {
                        Text("Source \(theme.noteRefs.count == 1 ? "note" : "notes") \(theme.noteRefs.map { String($0) }.joined(separator: ", "))")
                        Spacer()
                        Image(systemName: expandedSources.contains(index) ? "chevron.up" : "chevron.down")
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expandedSources.contains(index) ? "Expanded" : "Collapsed")
                .accessibilityHint("Shows or hides the original selected journal notes.")
                .accessibilityIdentifier("journalInsights.sources.\(index)")
                if expandedSources.contains(index) {
                    ForEach(theme.noteRefs, id: \.self) { ref in
                        if ref >= 1 && ref <= model.resultNotes.count {
                            Text(verbatim: "\(ref). \(model.resultNotes[ref - 1].text)")
                                .accessibilityIdentifier("journalInsights.source.\(ref)")
                        }
                    }
                }
            } header: { Text(verbatim: theme.title) }
        }
        Section("A question to sit with") { Text(verbatim: result.insight.reflectionQuestion) }
    }

    private func resetLabel(_ value: String?) -> String {
        guard let value else { return "at the next daily reset" }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        return date?.formatted(date: .abbreviated, time: .shortened) ?? value
    }
}
