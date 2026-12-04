import Foundation
import Testing
@testable import StillPointShared

struct JournalInsightsTests {
    @Test func consentRequestContainsOnlyNamedProviderAndSelectedIDs() throws {
        let id = "11111111-1111-4111-8111-111111111111"
        let request = JournalInsightConsentRequest(provider: .gemini, thoughtIds: [id])
        let data = try JSONEncoder().encode(request)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == Set(["consent", "provider", "thoughtIds"]))
        #expect(object["consent"] as? Bool == true)
        #expect(object["provider"] as? String == "gemini")
        #expect(object["thoughtIds"] as? [String] == [id])
    }

    @Test func unconfiguredStatusNeedsNoProviderMetadata() throws {
        let status = try JSONDecoder().decode(JournalInsightStatusDTO.self, from: Data("{\"configured\":false}".utf8))
        #expect(!status.configured)
        #expect(status.provider == nil)
        #expect(status.remaining == nil)
    }

    @Test func decodesServerReflectionAndSourceReferences() throws {
        let data = Data("""
        {"insight":{"summary":"Planning appears.","themes":[{"title":"Plans","observation":"Plans may be present.","noteRefs":[1]}],"reflectionQuestion":"What do you notice?"},"provider":"openai","thoughtIds":["11111111-1111-4111-8111-111111111111"],"remaining":2,"resetAt":"2026-12-04T00:00:00.000Z"}
        """.utf8)
        let value = try JSONDecoder().decode(JournalInsightResponseDTO.self, from: data)
        #expect(value.provider == .openai)
        #expect(value.insight.themes.first?.noteRefs == [1])
        #expect(value.remaining == 2)
    }

    @Test func journalFakeRejectsAStaleSceneBeforeReadingNotes() async throws {
        let key = "StillPoint.JournalInsightsTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let store = UITestAPIStore.makeForUnitTests(user: UserDTO(id: "journal-owner", email: "journal@example.test", username: "journal", isPublic: false, currentDay: 1), defaultsKey: key)
        for path in ["/api/thoughts", "/api/journal/insights"] {
            do {
                _ = try await store.journalRequest(method: "GET", path: path, body: nil, ownerId: "stale-owner")
                Issue.record("A stale scene read another account's journal")
            } catch is CancellationError { }
        }
        let data = try await store.journalRequest(method: "GET", path: "/api/thoughts", body: nil, ownerId: "journal-owner")
        #expect(try JSONDecoder().decode(ThoughtsResponse.self, from: data).thoughts.isEmpty)
    }
}
