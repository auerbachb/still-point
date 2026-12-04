import Foundation
import StillPointShared

@MainActor
@Observable
final class JournalInsightsViewModel {
    let ownerId: String
    private let generation: Int
    @ObservationIgnored private weak var appVM: AppViewModel?
    @ObservationIgnored private var requestID = UUID()
    var status: JournalInsightStatusDTO?
    var result: JournalInsightResponseDTO?
    var resultNotes: [ThoughtDTO] = []
    var busy = false
    var analyzing = false
    var error: String?

    init(appVM: AppViewModel) {
        self.appVM = appVM
        ownerId = appVM.currentUser?.id ?? ""
        generation = appVM.authGeneration
    }
    var isCurrent: Bool { appVM?.currentUser?.id == ownerId && appVM?.authGeneration == generation }

    func loadStatus() async {
        guard isCurrent, !Task.isCancelled, !busy else { return }
        let ticket = UUID(); requestID = ticket; busy = true
        defer { if requestID == ticket { busy = false; analyzing = false } }
        do {
            let value = try await APIClient.shared.getJournalInsightStatus(ownerId: ownerId)
            guard isCurrent, !Task.isCancelled, requestID == ticket else { return }
            status = value
        } catch { /* The ordinary journal remains usable without reflections. */ }
    }

    func generate(notes: [ThoughtDTO], provider: JournalAIProvider) async {
        guard isCurrent, !Task.isCancelled, !busy else { return }
        let ticket = UUID(); requestID = ticket; busy = true; analyzing = true; error = nil; result = nil; resultNotes = []
        defer { if requestID == ticket { busy = false; analyzing = false } }
        do {
            let value = try await APIClient.shared.createJournalInsight(provider: provider, thoughtIds: notes.map(\.id), ownerId: ownerId)
            guard isCurrent, !Task.isCancelled, requestID == ticket else { return }
            resultNotes = notes
            result = value
            status = JournalInsightStatusDTO(configured: true, provider: value.provider, providerLabel: status?.providerLabel, remaining: value.remaining, resetAt: value.resetAt)
        } catch {
            guard isCurrent, !Task.isCancelled, requestID == ticket else { return }
            let message = (error as? APIError)?.message ?? "Could not create a reflection. This request may count toward today's limit."
            // A failed provider attempt may still have consumed quota. Refresh
            // its metadata, without retaining or printing the private payload.
            let refreshed = try? await APIClient.shared.getJournalInsightStatus(ownerId: ownerId)
            guard isCurrent, !Task.isCancelled, requestID == ticket else { return }
            if let refreshed { status = refreshed }
            self.error = message
        }
    }

    func clear() {
        requestID = UUID()
        result = nil; resultNotes = []; error = nil; busy = false; analyzing = false
    }
}
