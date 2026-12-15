import CryptoKit
import Foundation
import Observation
import os

/// One clip session per signed-in account across every scene. A scene's own
/// user can outlive a sign-out in another window. Publish that change to
/// SwiftUI and revoke queued edits before removing any files.
@MainActor @Observable
public final class EncouragementAccess {
    public static let shared = EncouragementAccess()
    public private(set) var session: Session?

    public struct Session: Identifiable, Sendable {
        public let id = UUID()
        public let ownerId: String
        fileprivate let credentials: CredentialOwner
        fileprivate let adopted: CredentialOwner.Snapshot
        fileprivate let revoked = OSAllocatedUnfairLock(initialState: false)

        public var isActive: Bool {
            guard !revoked.withLock({ $0 }) else { return false }
            let current = credentials.snapshot
            if let confirmed = current.accountId { return confirmed == ownerId }
            // An offline cold start has an unknown owner. Token invalidation
            // also gives nil, but changes the generation before logout lands.
            return current.generation == adopted.generation
        }
    }

    public func adopt(_ ownerId: String, replacing previous: String?, credentials: CredentialOwner = .shared) {
        // Ignore late settings responses from a window still showing the old user.
        guard previous != ownerId else { return }
        let adopted = credentials.snapshot
        guard adopted.accountId == nil || adopted.accountId == ownerId else { return }
        if session?.ownerId == ownerId, session?.isActive == true { return }
        clear()
        session = Session(ownerId: ownerId, credentials: credentials, adopted: adopted)
    }

    public func clear() {
        session?.revoked.withLock { $0 = true }
        session = nil
    }
}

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

    public func save(session: EncouragementAccess.Session, nickname: String, audio: Data) throws -> [EncouragementClip] {
        try Task.checkCancellation()
        guard session.isActive else { throw CancellationError() }
        let ownerId = session.ownerId
        let name = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf16.count <= 24 else { throw EncouragementError.invalidName }
        guard EncouragementClip.validAudio(audio) else { throw EncouragementError.invalidAudio }
        var current = try clips(ownerId: ownerId)
        guard current.count < 3 else { throw EncouragementError.full }
        current.append(EncouragementClip(id: UUID(), nickname: name, audio: audio))
        try write(current, ownerId: ownerId)
        return current
    }

    public func remove(session: EncouragementAccess.Session, id: UUID) throws -> [EncouragementClip] {
        try Task.checkCancellation()
        guard session.isActive else { throw CancellationError() }
        let ownerId = session.ownerId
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
