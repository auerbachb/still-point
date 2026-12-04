import Foundation
import Testing
@testable import StillPointShared

struct IntentionsTests {
    @Test func clearingSelectionEncodesExplicitNullForReplacementPUT() throws {
        let prefs = IntentionPreferencesDTO(activeIntentionId: nil, remindersEnabled: false, useNoteInReminders: false, morningHour: 12, eveningHour: 19, stopHour: 22, tz: "America/New_York")
        let data = try JSONEncoder().encode(prefs)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["activeIntentionId"] is NSNull)
        #expect(json.count == 7)
        #expect(try JSONDecoder().decode(IntentionPreferencesDTO.self, from: data) == prefs)
    }

    @Test func decodesWebActiveAndFullStateWithoutExposingChatIdentifiers() throws {
        let data = Data("""
        {"intentions":[{"id":"8a283b25-d010-48c3-9fbd-e965f52a424f","title":"Build self-control","details":"Pause before reacting.","archived":false}],"selected":null,"preferences":{"activeIntentionId":null,"remindersEnabled":false,"useNoteInReminders":false,"morningHour":12,"eveningHour":19,"stopHour":22,"tz":"UTC"},"hasPreferences":false,"notes":[],"pushEnabled":false,"telegramConnected":false,"telegramConfigured":false}
        """.utf8)
        let state = try JSONDecoder().decode(IntentionStateDTO.self, from: data)
        #expect(state.intentions.first?.title == "Build self-control")
        #expect(!state.preferences.useNoteInReminders)
        let active = try JSONDecoder().decode(ActiveIntentionDTO.self, from: Data("{\"selected\":null,\"useNoteInReminders\":false}".utf8))
        #expect(active.selected == nil)
    }

    @Test func fakeRoundTripSelectionNotesArchiveAndOwnerIsolation() async throws {
        let key = "StillPoint.IntentionsTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let owner = "intentions-owner"
        let store = UITestAPIStore.makeForUnitTests(user: UserDTO(id: owner, email: "intentions@example.test", username: "intentions", isPublic: false, currentDay: 1), defaultsKey: key)
        let created = try await store.intentionRequest(method: "POST", path: "/api/intentions", body: JSONEncoder().encode(IntentionWrite(title: "Pause", details: "Before reacting")), ownerId: owner)
        let value = try #require(JSONDecoder().decode([String: IntentionDTO].self, from: created)["intention"])
        var prefs = IntentionPreferencesDTO(activeIntentionId: value.id, remindersEnabled: false, useNoteInReminders: false, morningHour: 12, eveningHour: 19, stopHour: 22, tz: "UTC")
        _ = try await store.intentionRequest(method: "PUT", path: "/api/intentions/preferences", body: JSONEncoder().encode(prefs), ownerId: owner)
        _ = try await store.intentionRequest(method: "POST", path: "/api/intentions/\(value.id)/notes", body: JSONEncoder().encode(["body": "Pause before snapping"]), ownerId: owner)
        var state = try await read(store, owner: owner)
        #expect(state.selected?.id == value.id)
        #expect(state.notes.first?.body == "Pause before snapping")
        _ = try await store.intentionRequest(method: "PATCH", path: "/api/intentions/\(value.id)", body: JSONEncoder().encode(["archived": true]), ownerId: owner)
        state = try await read(store, owner: owner)
        #expect(state.selected == nil)
        #expect(state.notes.count == 1)
        #expect(state.intentions.first?.archived == true)
        prefs.activeIntentionId = nil
        _ = try await store.intentionRequest(method: "PUT", path: "/api/intentions/preferences", body: JSONEncoder().encode(prefs), ownerId: owner)
        do {
            _ = try await store.intentionRequest(method: "GET", path: "/api/intentions", body: nil, ownerId: "another-account")
            Issue.record("A stale scene read another account's intentions")
        } catch is CancellationError { }
        let final = try await read(store, owner: owner)
        #expect(final.intentions.count == 1)
    }

    private func read(_ store: UITestAPIStore, owner: String) async throws -> IntentionStateDTO {
        try JSONDecoder().decode(IntentionStateDTO.self, from: await store.intentionRequest(method: "GET", path: "/api/intentions", body: nil, ownerId: owner))
    }
}
