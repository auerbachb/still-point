import Foundation

public struct IntentionDTO: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let details: String
    public let archived: Bool
}

public struct IntentionNoteDTO: Codable, Identifiable, Sendable {
    public let id: String
    public let intentionId: String
    public let body: String
    public let createdAt: String
}

public struct IntentionPreferencesDTO: Codable, Equatable, Sendable {
    public var activeIntentionId: String?
    public var remindersEnabled: Bool
    public var useNoteInReminders: Bool
    public var morningHour: Int
    public var eveningHour: Int
    public var stopHour: Int
    public var tz: String

    /// PUT replaces all preferences: nil selection must be JSON null, not absent.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let activeIntentionId { try c.encode(activeIntentionId, forKey: .activeIntentionId) }
        else { try c.encodeNil(forKey: .activeIntentionId) }
        try c.encode(remindersEnabled, forKey: .remindersEnabled)
        try c.encode(useNoteInReminders, forKey: .useNoteInReminders)
        try c.encode(morningHour, forKey: .morningHour)
        try c.encode(eveningHour, forKey: .eveningHour)
        try c.encode(stopHour, forKey: .stopHour)
        try c.encode(tz, forKey: .tz)
    }
}

public struct IntentionStateDTO: Codable, Sendable {
    public let intentions: [IntentionDTO]
    public let selected: IntentionDTO?
    public var preferences: IntentionPreferencesDTO
    public let hasPreferences: Bool
    public let notes: [IntentionNoteDTO]
    public let pushEnabled: Bool
    public let telegramConnected: Bool
    public let telegramConfigured: Bool
}

public struct ActiveIntentionDTO: Codable, Sendable {
    public let selected: IntentionDTO?
    public let useNoteInReminders: Bool
}

public struct IntentionWrite: Encodable, Sendable {
    public let title: String
    public let details: String
    public init(title: String, details: String) { self.title = title; self.details = details }
}

public struct TelegramIntentionLink: Decodable, Sendable {
    public let url: String
    public let expiresInSeconds: Int
}
