import Foundation

struct KnowledgeEvidenceRoute: Hashable {
    let cardID: String
}

struct KnowledgeConnection: Identifiable {
    let card: KnowledgeCard
    let sharedDates: Int
    var id: String { card.id }
}

enum KnowledgeConnections {
    static func related(to card: KnowledgeCard, in visibleCards: [KnowledgeCard],
                        timeZone: TimeZone = .current) -> [KnowledgeConnection] {
        guard let primary = Dates(card, timeZone: timeZone) else { return [] }
        let matches = visibleCards.compactMap { candidate -> KnowledgeConnection? in
            guard candidate.id != card.id, topicsConnect(card, candidate),
                  let other = Dates(candidate, timeZone: timeZone), primary.zone == other.zone else { return nil }
            // Require overlap in each corresponding group. Sharing a baseline alone, or
            // using the same dates in opposite groups, does not link the comparisons.
            let current = primary.current.intersection(other.current).count
            let comparison = primary.comparison.intersection(other.comparison).count
            guard current >= 3, comparison >= 3 else { return nil }
            return KnowledgeConnection(card: candidate, sharedDates: current + comparison)
        }
        let ordered = matches.sorted { lhs, rhs in
            let firstCrossTopic = lhs.card.topic != card.topic
            let secondCrossTopic = rhs.card.topic != card.topic
            if firstCrossTopic != secondCrossTopic { return firstCrossTopic }
            if lhs.sharedDates != rhs.sharedDates { return lhs.sharedDates > rhs.sharedDates }
            if lhs.card.rank != rhs.card.rank { return lhs.card.rank < rhs.card.rank }
            return lhs.id < rhs.id
        }
        // Keep the evidence screen focused and show more than one perspective where possible.
        var topics: Set<KnowledgeTopic> = []
        return Array(ordered.filter { topics.insert($0.card.topic).inserted }.prefix(3))
    }

    private struct Dates {
        let current: Set<Date>
        let comparison: Set<Date>
        let zone: TimeZone

        init?(_ card: KnowledgeCard, timeZone: TimeZone) {
            // The cycle card dates are window anchors, each representing three observations.
            guard card.id != "B022", let evidence = card.evidence else { return nil }
            let zone: TimeZone
            if let identifier = evidence.timeZoneID {
                guard let recordedZone = TimeZone(identifier: identifier) else { return nil }
                zone = recordedZone
            } else {
                zone = timeZone
            }
            let current = Set(evidence.current.points.map(\.date))
            let comparison = Set(evidence.comparison.points.map(\.date))
            guard current.isDisjoint(with: comparison) else { return nil }
            self.zone = zone
            self.current = current
            self.comparison = comparison
        }
    }

    private static func topicsConnect(_ first: KnowledgeCard, _ second: KnowledgeCard) -> Bool {
        if first.topic == second.topic { return true }
        if first.dependentTopics.contains(second.topic) || second.dependentTopics.contains(first.topic) { return true }
        return relatedTopics[first.topic, default: []].contains(second.topic)
    }

    private static let relatedTopics: [KnowledgeTopic: Set<KnowledgeTopic>] = [
        .sleep: [.heart, .breathing, .movement, .medication, .symptoms],
        .heart: [.sleep, .breathing, .movement, .illness],
        .breathing: [.sleep, .heart, .illness],
        .movement: [.sleep, .heart],
        .medication: [.sleep],
        .symptoms: [.sleep],
        .illness: [.heart, .breathing]
    ]
}
