import Foundation

/// One on-device choice record. Comparisons and readings are always rebuilt from their sources.
struct KnowledgeDeckPreferences: Codable, Equatable {
    var enabledTopics: Set<KnowledgeTopic> = []
    var hiddenTopics: Set<KnowledgeTopic> = []
    var savedCardIDs: [String] = []

    mutating func save(_ id: String) {
        savedCardIDs.removeAll { $0 == id }
        savedCardIDs.insert(id, at: 0)
    }

    mutating func unsave(_ id: String) {
        savedCardIDs.removeAll { $0 == id }
    }
}

/// Topic choices and bookmark IDs can reveal what a person tracks. The sensitive database
/// protects them at rest and removes them on the existing sensitive-records or all-data purge.
struct KnowledgeDeckPreferenceStore {
    let sensitive: SQLiteConnection
    let sampleData: Bool

    private var scope: String { sampleData ? "sample" : "personal" }

    func load() throws -> KnowledgeDeckPreferences {
        let rows = try sensitive.query("SELECT preferences FROM knowledge_deck_preferences WHERE scope = ?;",
                                       [.text(scope)])
        guard let data = rows.first?.data("preferences") else { return .init() }
        return try JSONDecoder().decode(KnowledgeDeckPreferences.self, from: data)
    }

    func save(_ preferences: KnowledgeDeckPreferences) throws {
        let data = try JSONEncoder().encode(preferences)
        try sensitive.run("""
            INSERT INTO knowledge_deck_preferences (scope, preferences) VALUES (?, ?)
            ON CONFLICT(scope) DO UPDATE SET preferences = excluded.preferences;
            """, [.text(scope), .blob(data)])
    }
}
