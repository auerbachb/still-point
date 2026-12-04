import Foundation

public enum JournalAIProvider: String, Codable, Equatable, Sendable { case gemini, openai }

public struct JournalInsightStatusDTO: Codable, Sendable {
    public let configured: Bool
    public let provider: JournalAIProvider?
    public let providerLabel: String?
    public let remaining: Int?
    public let resetAt: String?

    public init(configured: Bool, provider: JournalAIProvider? = nil, providerLabel: String? = nil, remaining: Int? = nil, resetAt: String? = nil) {
        self.configured = configured; self.provider = provider; self.providerLabel = providerLabel
        self.remaining = remaining; self.resetAt = resetAt
    }
}

public struct JournalInsightDTO: Codable, Sendable {
    public struct Theme: Codable, Sendable {
        public let title: String
        public let observation: String
        public let noteRefs: [Int]
    }
    public let summary: String
    public let themes: [Theme]
    public let reflectionQuestion: String
}

public struct JournalInsightResponseDTO: Codable, Sendable {
    public let insight: JournalInsightDTO
    public let provider: JournalAIProvider
    public let thoughtIds: [String]
    public let remaining: Int
    public let resetAt: String
}

public struct JournalInsightConsentRequest: Encodable, Sendable {
    public let consent = true
    public let provider: JournalAIProvider
    public let thoughtIds: [String]
    public init(provider: JournalAIProvider, thoughtIds: [String]) {
        self.provider = provider; self.thoughtIds = thoughtIds
    }
}
