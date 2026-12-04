import SwiftUI
import StillPointShared

@MainActor
@Observable
final class ThoughtJournalViewModel {
    private let ownerId: String
    private let generation: Int
    @ObservationIgnored private weak var appVM: AppViewModel?
    var thoughts: [ThoughtDTO] = []
    var isLoading = false
    var errorMessage: String?

    init(appVM: AppViewModel) {
        self.appVM = appVM
        ownerId = appVM.currentUser?.id ?? ""
        generation = appVM.authGeneration
    }
    private var isCurrent: Bool { appVM?.currentUser?.id == ownerId && appVM?.authGeneration == generation }

    /// Thoughts grouped by day number, sorted descending
    var groupedThoughts: [(dayNumber: Int, thoughts: [ThoughtDTO])] {
        let grouped = Dictionary(grouping: thoughts, by: { $0.dayNumber })
        return grouped
            .sorted { $0.key > $1.key }
            .map { (dayNumber: $0.key, thoughts: $0.value.sorted { $0.timeInSession < $1.timeInSession }) }
    }

    var totalCount: Int { thoughts.count }

    func load() async {
        guard isCurrent, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let value = try await APIClient.shared.getJournalThoughts(ownerId: ownerId)
            guard isCurrent, !Task.isCancelled else { return }
            thoughts = value
        } catch {
            guard isCurrent, !Task.isCancelled else { return }
            errorMessage = "Failed to load thoughts. Check your connection."
        }
    }
}
