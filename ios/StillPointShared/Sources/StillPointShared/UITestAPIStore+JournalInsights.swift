import Foundation

extension UITestAPIStore {
    /// The account-keyed UI-test seam never calls an external AI provider.
    func journalRequest(method: String, path: String, body: Data?, ownerId: String) throws -> Data {
        try ensureAuthenticated()
        guard store.user.id == ownerId else { throw CancellationError() }
        let enabled = ProcessInfo.processInfo.environment["SP_UI_TEST_JOURNAL_INSIGHTS"] == "1"
        func encoded<T: Encodable>(_ value: T) throws -> Data { try JSONEncoder().encode(value) }
        let sample = ThoughtDTO(id: "11111111-1111-4111-8111-111111111111", sessionId: "test-sit", dayNumber: 2, timeInSession: -1, text: "I keep planning tomorrow during my sit.")
        let second = ThoughtDTO(id: "22222222-2222-4222-8222-222222222222", sessionId: "test-sit", dayNumber: 1, timeInSession: 10, text: "A private note I did not select.")
        if path == "/api/thoughts", method == "GET" {
            return try encoded(ThoughtsResponse(thoughts: enabled ? [sample, second] : getThoughts()))
        }
        let today = String(ISO8601DateFormatter().string(from: Date()).prefix(10))
        let usageKey = ownerId + ":" + today
        let used = journalInsightAttempts[usageKey] ?? 0
        let reset = ISO8601DateFormatter().string(from: Date().addingTimeInterval(24 * 60 * 60))
        if path == "/api/journal/insights", method == "GET" {
            return try encoded(JournalInsightStatusDTO(configured: enabled, provider: enabled ? .gemini : nil, providerLabel: enabled ? "Google Gemini" : nil, remaining: enabled ? max(0, 3 - used) : nil, resetAt: enabled ? reset : nil))
        }
        if enabled, path == "/api/journal/insights", method == "POST", let body {
            struct Input: Decodable { let consent: Bool; let provider: JournalAIProvider; let thoughtIds: [String] }
            let input = try JSONDecoder().decode(Input.self, from: body)
            guard input.consent, input.provider == .gemini, !input.thoughtIds.isEmpty, Set(input.thoughtIds).isSubset(of: Set([sample.id, second.id])) else { throw APIError(status: 400, message: "Review your selected notes and provider") }
            guard used < 3 else { throw APIError(status: 429, message: "Today's three reflection requests have been used") }
            journalInsightAttempts[usageKey] = used + 1
            if ProcessInfo.processInfo.environment["SP_UI_TEST_JOURNAL_INSIGHTS_FAILURE"] == "1" { throw APIError(status: 502, message: "Could not create a reflection. This attempt counts toward today's limit") }
            let reflection = JournalInsightDTO(summary: "Planning appears in the selected note.", themes: [.init(title: "Plans", observation: "You may notice thoughts about tomorrow.", noteRefs: [1])], reflectionQuestion: "What felt most present?")
            return try encoded(JournalInsightResponseDTO(insight: reflection, provider: .gemini, thoughtIds: input.thoughtIds, remaining: 2 - used, resetAt: reset))
        }
        throw APIError(status: 501, message: "Journal reflection unavailable in UI-test mode")
    }
}
