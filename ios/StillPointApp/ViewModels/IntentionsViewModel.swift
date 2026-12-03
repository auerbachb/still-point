import Foundation
import StillPointShared

@MainActor
@Observable
final class IntentionsViewModel {
    let ownerId: String
    let generation: Int
    @ObservationIgnored weak var appVM: AppViewModel?
    var state: IntentionStateDTO?
    var busy = false
    var error: String?
    var telegramURL: URL?

    init(appVM: AppViewModel) {
        self.appVM = appVM
        ownerId = appVM.currentUser?.id ?? ""
        generation = appVM.authGeneration
    }

    var isCurrent: Bool { appVM?.currentUser?.id == ownerId && appVM?.authGeneration == generation }

    func load() async {
        guard isCurrent, !busy else { return }
        busy = true; error = nil
        defer { busy = false }
        do { try await refresh() }
        catch is CancellationError { if isCurrent && !Task.isCancelled { self.error = "Could not verify this account. Reconnect and try again." } }
        catch { if isCurrent { self.error = "Could not load intentions. Please try again." } }
    }

    private func refresh() async throws {
        let value = try await APIClient.shared.getIntentions(ownerId: ownerId)
        guard isCurrent, !Task.isCancelled else { throw CancellationError() }
        var fresh = value
        if !fresh.hasPreferences { fresh.preferences.tz = TimeZone.current.identifier }
        state = fresh
    }

    func perform(_ operation: () async throws -> Void) async {
        guard isCurrent, !busy else { return }
        busy = true; error = nil
        defer { busy = false }
        do {
            try await operation()
            guard isCurrent else { return }
            try await refresh()
        } catch is CancellationError { if isCurrent && !Task.isCancelled { self.error = "This change was not confirmed. Reconnect and try again." } }
        catch { if isCurrent { self.error = (error as? APIError)?.message ?? "Could not save. Please try again." } }
    }

    func save(id: String?, title: String, details: String) async -> Bool {
        guard isCurrent, !busy else { return false }
        await perform { try await APIClient.shared.saveIntention(id: id, value: IntentionWrite(title: title.trimmingCharacters(in: .whitespacesAndNewlines), details: details.trimmingCharacters(in: .whitespacesAndNewlines)), ownerId: ownerId) }
        return isCurrent && !Task.isCancelled && error == nil
    }

    func select(_ id: String?) async {
        guard var prefs = state?.preferences else { return }
        prefs.activeIntentionId = id
        if id == nil { prefs.remindersEnabled = false }
        await savePreferences(prefs)
    }

    func savePreferences(_ prefs: IntentionPreferencesDTO) async {
        await perform { try await APIClient.shared.saveIntentionPreferences(prefs, ownerId: ownerId) }
    }

    func archive(_ intention: IntentionDTO) async {
        await perform { try await APIClient.shared.archiveIntention(id: intention.id, archived: !intention.archived, ownerId: ownerId) }
    }

    func connectTelegram() async {
        await perform {
            let link = try await APIClient.shared.connectIntentionTelegram(ownerId: ownerId)
            guard isCurrent, let url = URL(string: link.url), url.scheme == "https", url.host == "t.me" else { throw CancellationError() }
            telegramURL = url
        }
    }

    func disconnectTelegram() async {
        await perform { try await APIClient.shared.disconnectIntentionTelegram(ownerId: ownerId) }
        telegramURL = nil
    }
}
