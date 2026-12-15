import Foundation
import Observation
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

    @MainActor
    private func session(_ owner: String) throws -> EncouragementAccess.Session {
        let access = EncouragementAccess()
        access.adopt(owner, replacing: nil, credentials: CredentialOwner())
        return try #require(access.session)
    }

    @MainActor
    @Test func logoutInvalidatesBothWindowsAndRejectsQueuedEdits() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = EncouragementStore(directory: dir)
        let credentials = CredentialOwner()
        let access = EncouragementAccess()
        access.adopt("A", replacing: nil, credentials: credentials)
        let offline = try #require(access.session)
        #expect(offline.isActive)
        let clips = try await store.save(session: offline, nickname: "One", audio: Data([1]))
        let clip = try #require(clips.first)
        credentials.confirm(accountId: "A", ifStillCurrent: credentials.snapshot)
        #expect(offline.isActive)

        await confirmation("each window drops its panel", expectedCount: 2) { changed in
            for _ in 0..<2 {
                withObservationTracking { _ = access.session } onChange: { changed() }
            }
            credentials.invalidate()
            #expect(!offline.isActive)
            access.clear()
        }
        access.adopt("A", replacing: "A", credentials: credentials)
        #expect(access.session == nil)
        credentials.publish(accountId: "A")
        access.adopt("A", replacing: nil, credentials: credentials)
        #expect(access.session?.isActive == true)
        #expect(!offline.isActive)
        await #expect(throws: CancellationError.self) {
            try await store.remove(session: offline, id: clip.id)
        }
        try await store.clear(ownerId: "A")
        await #expect(throws: CancellationError.self) {
            try await store.save(session: offline, nickname: "Late", audio: Data([2]))
        }
        #expect(try await store.clips(ownerId: "A").isEmpty)
    }

    @MainActor
    @Test func accountReplacementStopsOldSessionAndRejectsStaleAdoption() throws {
        let credentials = CredentialOwner()
        let access = EncouragementAccess()
        credentials.publish(accountId: "A")
        access.adopt("A", replacing: nil, credentials: credentials)
        let original = try #require(access.session)
        credentials.publish(accountId: "B")
        #expect(!original.isActive)
        access.adopt("B", replacing: "A", credentials: credentials)
        access.adopt("A", replacing: nil, credentials: credentials)
        #expect(access.session?.ownerId == "B")
        #expect(access.session?.isActive == true)
        credentials.publish(accountId: "A")
        #expect(!original.isActive)
    }

    @Test func localClipsSurviveRestartAndRemainIsolated() async throws {
        let sessionA = try await session("A")
        let sessionB = try await session("B")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = EncouragementStore(directory: dir)
        let audio = Data([42])
        let first = try await store.save(session: sessionA, nickname: "  Gentle  ", audio: audio)
        let id = try #require(first.first?.id)
        #expect(first.first?.nickname == "Gentle")
        let reopened = EncouragementStore(directory: dir)
        let restored = try await reopened.clips(ownerId: "A")
        #expect(restored.first?.audio == audio)
        #expect(restored.first?.id == id)
        let other = try await store.clips(ownerId: "B")
        #expect(other.isEmpty)
        _ = try await store.save(session: sessionB, nickname: "Own", audio: audio)
        let wrongOwner = try await store.remove(session: sessionB, id: id)
        #expect(wrongOwner.count == 1)
        let deleted = try await store.remove(session: sessionA, id: id)
        #expect(deleted.isEmpty)
        try await store.clear(ownerId: "B")
        let afterClear = try await reopened.clips(ownerId: "B")
        #expect(afterClear.isEmpty)
    }

    @Test func concurrentSavesRespectThreeSlotsAndDeletionReopensOne() async throws {
        let sessionA = try await session("A")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = EncouragementStore(directory: dir)
        let audio = Data([1, 2])
        await withTaskGroup(of: Void.self) { tasks in
            for index in 1...6 {
                tasks.addTask { _ = try? await store.save(session: sessionA, nickname: String(index), audio: audio) }
            }
        }
        let full = try await store.clips(ownerId: "A")
        #expect(full.count == 3)
        let first = try #require(full.first)
        _ = try await store.remove(session: sessionA, id: first.id)
        let blank = try? await store.save(session: sessionA, nickname: " ", audio: audio)
        #expect(blank == nil)
        let saved = try await store.save(session: sessionA, nickname: "Return", audio: audio)
        #expect(saved.count == 3)
        #expect(saved.last?.nickname == "Return")
    }
}
