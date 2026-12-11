import Foundation

/// The coach boundary has no transcript input: only the current question and the permitted
/// named summary. A prepared value freezes the preview and the bytes handed to the client.
enum AICoachRequestBuilder {
    // Matches the server's per-message Unicode code-point limit, including combining marks.
    static let maximumContentCharacters = 4_000
    enum PreparationError: Error, Equatable { case emptyQuery, queryTooLong, contextTooLong }

    struct PreparedRequest: Identifiable {
        let id = UUID()
        let query: String
        let contextText: String
        let messages: [AICoachMessage]
    }

    static func prepare(query: String, bundle: AICoachContextAssembler.ContextBundle,
                        language: AppLanguage, systemPreamble: String) throws -> PreparedRequest {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw PreparationError.emptyQuery }
        guard query.unicodeScalars.count <= maximumContentCharacters else {
            throw PreparationError.queryTooLong
        }
        let context = AICoachContextAssembler.renderForRequest(bundle, language: language)
        let system = systemPreamble + "\n\n" + context
        guard system.unicodeScalars.count <= maximumContentCharacters else {
            throw PreparationError.contextTooLong
        }
        return PreparedRequest(query: query, contextText: context, messages: [
            AICoachMessage(role: .system, content: system),
            AICoachMessage(role: .user, content: query),
        ])
    }
}
