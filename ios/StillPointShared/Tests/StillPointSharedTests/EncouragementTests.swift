import Foundation
import Testing
@testable import StillPointShared

struct EncouragementTests {
    @Test func consentAndPayloadMatchWebContract() throws {
        #expect(throws: EncouragementError.self) {
            try EncouragementRequest(ownerId: "A", message: "Hello", consented: false)
        }
        #expect(throws: EncouragementError.self) {
            try EncouragementRequest(ownerId: "A", message: " \n ", consented: true)
        }
        #expect(throws: EncouragementError.self) {
            try EncouragementRequest(ownerId: "A", message: String(repeating: "🌿", count: 121), consented: true)
        }
        let request = try EncouragementRequest(ownerId: "A", message: "  Begin again ", consented: true)
        let json = try JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(request))
        #expect(json == ["ownerId": "A", "consent": "openai-elevenlabs-v1", "message": "Begin again"])
        let status = try JSONDecoder().decode(EncouragementStatus.self, from: Data(#"{"configured":false}"#.utf8))
        #expect(!status.configured)
        #expect(status.remaining == nil)
    }

    @Test func rejectInvalidBinaryAndQuota() throws {
        let audio = Data([1, 2, 3])
        let valid = try EncouragementPreview(audio: audio, mimeType: "audio/mpeg", remaining: 2)
        #expect(valid.audio == audio)
        for (bytes, type, remaining) in [
            (Data(), "audio/mpeg", 0), (audio, "application/json", 0),
            (Data(count: 512_001), "audio/mpeg", 1), (audio, "audio/mpeg", 3)
        ] {
            #expect(throws: EncouragementError.self) {
                try EncouragementPreview(audio: bytes, mimeType: type, remaining: remaining)
            }
        }
    }

    @Test func localClipsSurviveRestartAndRemainIsolated() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = EncouragementStore(directory: dir)
        let audio = Data([42])
        let first = try await store.save(ownerId: "A", nickname: "  Gentle  ", audio: audio)
        let id = try #require(first.first?.id)
        #expect(first.first?.nickname == "Gentle")
        let reopened = EncouragementStore(directory: dir)
        let restored = try await reopened.clips(ownerId: "A")
        #expect(restored.first?.audio == audio)
        #expect(restored.first?.id == id)
        let other = try await store.clips(ownerId: "B")
        #expect(other.isEmpty)
        _ = try await store.save(ownerId: "B", nickname: "Own", audio: audio)
        let wrongOwner = try await store.remove(ownerId: "B", id: id)
        #expect(wrongOwner.count == 1)
        let deleted = try await store.remove(ownerId: "A", id: id)
        #expect(deleted.isEmpty)
        try await store.clear(ownerId: "B")
        let afterClear = try await reopened.clips(ownerId: "B")
        #expect(afterClear.isEmpty)
    }

    @Test func concurrentSavesRespectThreeSlotsAndDeletionReopensOne() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = EncouragementStore(directory: dir)
        let audio = Data([1, 2])
        await withTaskGroup(of: Void.self) { tasks in
            for index in 1...6 {
                tasks.addTask { _ = try? await store.save(ownerId: "A", nickname: String(index), audio: audio) }
            }
        }
        let full = try await store.clips(ownerId: "A")
        #expect(full.count == 3)
        let first = try #require(full.first)
        _ = try await store.remove(ownerId: "A", id: first.id)
        let blank = try? await store.save(ownerId: "A", nickname: " ", audio: audio)
        #expect(blank == nil)
        let saved = try await store.save(ownerId: "A", nickname: "Return", audio: audio)
        #expect(saved.count == 3)
        #expect(saved.last?.nickname == "Return")
    }
}
