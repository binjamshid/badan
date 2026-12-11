import Foundation

/// Builds the daily order from data-backed priority, chosen interests, and earlier reviews.
/// Today's feedback changes what is left to review, and shapes the ranking starting tomorrow.
enum KnowledgeDeckRanking {
    static let pageSize = 5

    static func nextLimit(revealed: Int, reviewedToday: Int) -> Int {
        max(revealed, reviewedToday) + pageSize
    }

    static func ordered(
        _ cards: [KnowledgeCard],
        preferences: KnowledgeDeckPreferences?,
        date: Date,
        timeZone: String
    ) -> [KnowledgeCard] {
        let calendar = DayAttribution.calendar(tz: timeZone)
        let day = DayAttribution.localDayKey(date, tz: timeZone)
        let start = calendar.startOfDay(for: date)
        let interest = preferences?.interests ?? []
        let earlier = (preferences?.reviews ?? []).filter { $0.day < day && $0.date <= date }
        let reviewed = Set(earlier.map(\.cardID)).union(preferences?.savedCardIDs ?? [])
        var topicFeedback: [KnowledgeTopic: Int] = [:]
        var lastReview: [String: Date] = [:]
        for review in earlier {
            lastReview[review.cardID] = max(lastReview[review.cardID] ?? .distantPast, review.date)
            let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: review.date), to: start).day ?? 90
            let weight = age <= 7 ? 4 : age <= 21 ? 2 : age <= 45 ? 1 : 0
            topicFeedback[review.topic, default: 0] += weight * (review.saved ? 3 : -1)
        }

        let priority: (KnowledgeCard) -> Int = { card in
            var score = KnowledgeFeed.priority(card)
            if interest.contains(card.topic) { score -= 14 }
            let contribution = (topicFeedback[card.topic] ?? 0) / 2
            score -= min(12, max(-8, contribution))
            if let last = lastReview[card.id] {
                let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: start).day ?? 90
                if age <= 3 { score += 28 }
            }
            return score
        }
        let scored = cards.map { (card: $0, value: priority($0)) }
        let ranked = scored.sorted { left, right in
            left.value == right.value ? left.card.id < right.card.id : left.value < right.value
        }.map(\.card)
        return diversePages(ranked, reviewed: reviewed)
    }

    private static func diversePages(_ ranked: [KnowledgeCard], reviewed: Set<String>) -> [KnowledgeCard] {
        var remaining = ranked
        var result: [KnowledgeCard] = []
        while !remaining.isEmpty {
            var page: [KnowledgeCard] = []
            var topicUses: [KnowledgeTopic: Int] = [:]
            for _ in 0..<pageSize {
                guard !remaining.isEmpty else { break }
                // Reserve one slot for an eligible card the user hasn't previously reviewed.
                // This works even if manual interests or learned preferences point elsewhere.
                let reserveDiscovery = page.count == pageSize - 1 && page.allSatisfy { reviewed.contains($0.id) }
                let discovery = reserveDiscovery ? remaining.firstIndex { !reviewed.contains($0.id) } : nil
                let varied = remaining.firstIndex { topicUses[$0.topic, default: 0] < 2 }
                let card = remaining.remove(at: discovery ?? varied ?? 0)
                page.append(card)
                topicUses[card.topic, default: 0] += 1
            }
            result += page
        }
        return result
    }
}
