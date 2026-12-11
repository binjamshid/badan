import Foundation

/// One on-device choice record. Comparisons and readings are always rebuilt from their sources.
struct KnowledgeDeckPreferences: Codable, Equatable {
    var enabledTopics: Set<KnowledgeTopic> = []
    var hiddenTopics: Set<KnowledgeTopic> = []
    var savedCardIDs: [String] = []
    var interests: Set<KnowledgeTopic> = []
    private(set) var reviews: [KnowledgeDeckReview] = []

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabledTopics = try values.decodeIfPresent(Set<KnowledgeTopic>.self, forKey: .enabledTopics) ?? []
        hiddenTopics = try values.decodeIfPresent(Set<KnowledgeTopic>.self, forKey: .hiddenTopics) ?? []
        savedCardIDs = try values.decodeIfPresent([String].self, forKey: .savedCardIDs) ?? []
        interests = try values.decodeIfPresent(Set<KnowledgeTopic>.self, forKey: .interests) ?? []
        reviews = try values.decodeIfPresent([KnowledgeDeckReview].self, forKey: .reviews) ?? []
    }

    mutating func save(_ id: String) {
        savedCardIDs.removeAll { $0 == id }
        savedCardIDs.insert(id, at: 0)
    }

    mutating func unsave(_ id: String) {
        savedCardIDs.removeAll { $0 == id }
    }

    mutating func record(_ card: KnowledgeCard, saved: Bool, at date: Date, day: String) {
        reviews.removeAll { $0.cardID == card.id && $0.day == day }
        reviews.append(.init(cardID: card.id, topic: card.topic, saved: saved, date: date, day: day))
        // Keep a bounded history. The current day's interactions still set the daily budget.
        reviews = Array(reviews.suffix(500))
    }

    mutating func resetLearning() {
        reviews.removeAll()
    }
}

struct KnowledgeDeckReview: Codable, Equatable {
    let cardID: String
    let topic: KnowledgeTopic
    let saved: Bool
    let date: Date
    let day: String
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
