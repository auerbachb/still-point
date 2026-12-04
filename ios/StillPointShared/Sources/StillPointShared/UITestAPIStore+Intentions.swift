import Foundation

/// In-memory, account-keyed fake for native UI tests; never calls a live bot.
struct UITestIntentionState {
    var intentions: [IntentionDTO] = []
    var notes: [IntentionNoteDTO] = []
    var preferences = IntentionPreferencesDTO(activeIntentionId: nil, remindersEnabled: false, useNoteInReminders: false, morningHour: 12, eveningHour: 19, stopHour: 22, tz: "UTC")
    var hasPreferences = false
}

extension UITestAPIStore {
    func intentionRequest(method: String, path: String, body: Data?, ownerId: String) throws -> Data {
        try ensureAuthenticated()
        guard store.user.id == ownerId else { throw CancellationError() }
        var state = intentionAccounts[ownerId] ?? UITestIntentionState()
        defer { intentionAccounts[ownerId] = state }
        let input = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        func encoded<T: Encodable>(_ value: T) throws -> Data { try JSONEncoder().encode(value) }
        func wrapped<T: Encodable>(_ name: String, _ value: T) throws -> Data { try encoded([name: value]) }
        let selected = state.intentions.first { $0.id == state.preferences.activeIntentionId && !$0.archived }
        if path == "/api/intentions/active", method == "GET" {
            return try encoded(ActiveIntentionDTO(selected: selected, useNoteInReminders: state.preferences.useNoteInReminders))
        }
        if path == "/api/intentions", method == "GET" {
            return try encoded(IntentionStateDTO(intentions: state.intentions, selected: selected, preferences: state.preferences, hasPreferences: state.hasPreferences, notes: state.notes, pushEnabled: false, telegramConnected: false, telegramConfigured: false))
        }
        if path == "/api/intentions/preferences", method == "PUT", let body {
            state.preferences = try JSONDecoder().decode(IntentionPreferencesDTO.self, from: body)
            state.hasPreferences = true
            return try wrapped("preferences", state.preferences)
        }
        if path == "/api/intentions", method == "POST", let title = input["title"] as? String {
            let value = IntentionDTO(id: UUID().uuidString, title: title, details: input["details"] as? String ?? "", archived: false)
            state.intentions.append(value)
            return try wrapped("intention", value)
        }
        let parts = path.split(separator: "/")
        if parts.count >= 3, let index = state.intentions.firstIndex(where: { $0.id == String(parts[2]) }) {
            let previous = state.intentions[index]
            if method == "PATCH", parts.count == 3 {
                let value = IntentionDTO(id: previous.id, title: input["title"] as? String ?? previous.title, details: input["details"] as? String ?? previous.details, archived: input["archived"] as? Bool ?? previous.archived)
                state.intentions[index] = value
                if value.archived, state.preferences.activeIntentionId == value.id {
                    state.preferences.activeIntentionId = nil
                    state.preferences.remindersEnabled = false
                }
                return try wrapped("intention", value)
            }
            if method == "POST", parts.count == 4, parts[3] == "notes", let note = input["body"] as? String {
                if ProcessInfo.processInfo.environment["SP_UI_TEST_INTENTION_NOTE_FAILURE"] == "1" {
                    throw APIError(status: 503, message: "Note save unavailable")
                }
                let value = IntentionNoteDTO(id: UUID().uuidString, intentionId: previous.id, body: note, createdAt: ISO8601DateFormatter().string(from: Date()))
                state.notes.insert(value, at: 0)
                return try wrapped("note", value)
            }
        }
        throw APIError(status: 501, message: "Intention endpoint unavailable in UI-test mode")
    }
}
