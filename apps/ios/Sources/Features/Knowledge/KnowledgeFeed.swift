import Foundation

/// Read only. Opening the deck neither prompts for new Health access nor writes health history.
@MainActor
enum KnowledgeFeed {
    static func load(_ env: AppEnvironment, topics: Set<KnowledgeTopic>,
                     hiddenTopics: Set<KnowledgeTopic> = []) -> [KnowledgeCard] {
        let tailored = env.profile.sensitiveModulesEnabled
            ? (try? TailoredKnowledgeCards.load(env, topics: topics)) ?? [] : []
        let eligibleTailored = tailored.filter { topics.contains($0.topic) }
        let comparisons = (try? GeneralKnowledgeCards.load(
            env, tailored: eligibleTailored,
            includeFatigue: env.profile.sensitiveModulesEnabled && topics.contains(.symptoms),
            hiddenTopics: hiddenTopics
        )) ?? KnowledgeBodyInterpretation.apply(to: eligibleTailored, hiddenTopics: hiddenTopics)
        let education = KnowledgeCatalog.education.filter { $0.isVisible(hiding: hiddenTopics) }
        return ranked(comparisons + education)
    }

    static func ranked(_ cards: [KnowledgeCard]) -> [KnowledgeCard] {
        cards.sorted { first, second in
            let firstKey = priority(first)
            let secondKey = priority(second)
            return firstKey == secondKey ? first.id < second.id : firstKey < secondKey
        }
    }

    nonisolated static func priority(_ card: KnowledgeCard) -> Int {
        guard let evidence = card.evidence else { return 300 + card.rank }
        // Topically relevant personal findings and repeatable comparisons earn a modest boost.
        let relatedChange = card.bodyContext?.companion?.evidence.confidence == .strong ? 2 : 0
        return card.rank - (card.topic.isTailored ? 3 : 0) - (evidence.confidence == .strong ? 4 : 0) - relatedChange
    }
}
