import CryptoKit
import Foundation

public struct EncouragementStatus: Codable, Sendable {
    public let configured: Bool
    public let ownerId: String?
    public let remaining: Int?
}

enum EncouragementError: Error {
    case invalidMessage, invalidAudio, invalidName, full, invalidOwner
}

/// Keep the native consent contract in sync with src/lib/encouragement.ts.
/// The nickname and any journal or session data stay off the wire.
struct EncouragementRequest: Encodable, Sendable {
    let consent = "openai-elevenlabs-v1"
    let ownerId: String
    let message: String

    init(ownerId: String, message: String, consented: Bool) throws {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard consented, !trimmed.isEmpty, trimmed.utf16.count <= 240 else {
            throw EncouragementError.invalidMessage
        }
        self.ownerId = ownerId
        self.message = trimmed
    }
}

public struct EncouragementPreview: Sendable {
    public let audio: Data
    public let remaining: Int

    init(audio: Data, mimeType: String?, remaining: Int?) throws {
        guard mimeType == "audio/mpeg", EncouragementClip.validAudio(audio),
              let remaining, (0...2).contains(remaining) else {
            throw EncouragementError.invalidAudio
        }
        self.audio = audio
        self.remaining = remaining
    }
}

public struct EncouragementClip: Codable, Identifiable, Sendable {
    public let id: UUID
    public let nickname: String
    public let audio: Data

    static func validAudio(_ data: Data) -> Bool { (1...512_000).contains(data.count) }
}

/// One protected local file per account. No text prompts, no shared app
/// group, and no cloud backup. Serialize edits from different iPad windows.
public actor EncouragementStore {
    public static let shared = EncouragementStore(
        directory: URL.applicationSupportDirectory.appendingPathComponent(
            ProcessInfo.processInfo.environment["SP_UI_TEST_MODE"] != nil ? "UITestEncouragement" : "Encouragement",
            isDirectory: true
        )
    )
    private let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    private func file(for ownerId: String) throws -> URL {
        guard !ownerId.isEmpty else { throw EncouragementError.invalidOwner }
        let digest = SHA256.hash(data: Data(ownerId.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest + ".plist")
    }

    public func clips(ownerId: String) throws -> [EncouragementClip] {
        let url = try file(for: ownerId)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        let clips = try PropertyListDecoder().decode([EncouragementClip].self, from: data)
        guard clips.count <= 3, clips.allSatisfy({ EncouragementClip.validAudio($0.audio) }) else {
            throw EncouragementError.invalidAudio
        }
        return clips
    }

    public func save(ownerId: String, nickname: String, audio: Data) throws -> [EncouragementClip] {
        try Task.checkCancellation()
        let name = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf16.count <= 24 else { throw EncouragementError.invalidName }
        guard EncouragementClip.validAudio(audio) else { throw EncouragementError.invalidAudio }
        var current = try clips(ownerId: ownerId)
        guard current.count < 3 else { throw EncouragementError.full }
        current.append(EncouragementClip(id: UUID(), nickname: name, audio: audio))
        try write(current, ownerId: ownerId)
        return current
    }

    public func remove(ownerId: String, id: UUID) throws -> [EncouragementClip] {
        try Task.checkCancellation()
        let current = try clips(ownerId: ownerId).filter { $0.id != id }
        if current.isEmpty { try clear(ownerId: ownerId) }
        else { try write(current, ownerId: ownerId) }
        return current
    }

    public func clear(ownerId: String) throws {
        let url = try file(for: ownerId)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private func write(_ clips: [EncouragementClip], ownerId: String) throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        let data = try PropertyListEncoder().encode(clips)
        #if os(iOS)
        try data.write(to: file(for: ownerId), options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file(for: ownerId), options: .atomic)
        #endif
    }
}
