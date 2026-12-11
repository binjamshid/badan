import Foundation

struct KnowledgeEvidenceRoute: Hashable {
    let cardID: String
}

struct KnowledgeConnection: Identifiable {
    let card: KnowledgeCard
    let sharedDates: Int
    let matched: KnowledgeMatchedComparison?
    var id: String { card.id }
}

struct KnowledgeMatchedComparison {
    struct Reading {
        let title: LocalizedString
        let currentLabel: LocalizedString
        let comparisonLabel: LocalizedString
        let current: Double
        let comparison: Double
        let unit: LocalizedString
        let directionReversed: Bool
    }

    let primary: Reading
    let related: Reading
    let currentDates: [Date]
    let comparisonDates: [Date]
    let timeZone: TimeZone
}

enum KnowledgeConnections {
    static func related(to card: KnowledgeCard, in visibleCards: [KnowledgeCard],
                        timeZone: TimeZone = .current) -> [KnowledgeConnection] {
        let matches = visibleCards.compactMap { connection(from: card, to: $0, timeZone: timeZone) }
        let ordered = matches.sorted { lhs, rhs in
            let firstCrossTopic = lhs.card.topic != card.topic
            let secondCrossTopic = rhs.card.topic != card.topic
            if firstCrossTopic != secondCrossTopic { return firstCrossTopic }
            if (lhs.matched != nil) != (rhs.matched != nil) { return lhs.matched != nil }
            if lhs.sharedDates != rhs.sharedDates { return lhs.sharedDates > rhs.sharedDates }
            if lhs.card.rank != rhs.card.rank { return lhs.card.rank < rhs.card.rank }
            return lhs.id < rhs.id
        }
        // Keep the evidence screen focused and show more than one perspective where possible.
        var topics: Set<KnowledgeTopic> = []
        return Array(ordered.filter { topics.insert($0.card.topic).inserted }.prefix(3))
    }

    static func connection(from card: KnowledgeCard, to candidate: KnowledgeCard,
                           timeZone: TimeZone = .current) -> KnowledgeConnection? {
        guard candidate.id != card.id, topicsConnect(card, candidate),
              let primary = Dates(card, timeZone: timeZone), let other = Dates(candidate, timeZone: timeZone),
              primary.zone == other.zone else { return nil }
        // Each date must have the same role in both comparisons.
        let current = primary.current.intersection(other.current)
        let comparison = primary.comparison.intersection(other.comparison)
        guard current.count >= 3, comparison.count >= 3 else { return nil }
        let matched = compare(card, candidate, current: current, comparison: comparison, zone: primary.zone)
        return KnowledgeConnection(card: candidate, sharedDates: current.count + comparison.count, matched: matched)
    }

    private static func compare(_ card: KnowledgeCard, _ candidate: KnowledgeCard,
                                current: Set<Date>, comparison: Set<Date>, zone: TimeZone) -> KnowledgeMatchedComparison? {
        guard current.count >= 5, comparison.count >= 5,
              let first = reading(card, current: current, comparison: comparison),
              let second = reading(candidate, current: current, comparison: comparison) else { return nil }
        return KnowledgeMatchedComparison(primary: first, related: second, currentDates: current.sorted(),
                                          comparisonDates: comparison.sorted(), timeZone: zone)
    }

    private static func reading(_ card: KnowledgeCard, current: Set<Date>,
                                comparison: Set<Date>) -> KnowledgeMatchedComparison.Reading? {
        guard let evidence = card.evidence else { return nil }
        let observed = evidence.current.points.filter { current.contains($0.date) && $0.value.isFinite }
        let reference = evidence.comparison.points.filter { comparison.contains($0.date) && $0.value.isFinite }
        guard observed.count == current.count, reference.count == comparison.count,
              Set(observed.map(\.date)) == current, Set(reference.map(\.date)) == comparison else { return nil }
        let currentGroup = KnowledgeGroup(label: evidence.current.label, points: observed)
        let comparisonGroup = KnowledgeGroup(label: evidence.comparison.label, points: reference)
        guard let a = currentGroup.median, let b = comparisonGroup.median,
              let allA = evidence.current.median, let allB = evidence.comparison.median else { return nil }
        let subsetChange = a - b
        let fullChange = allA - allB
        // Ignore sub-display rounding differences when deciding whether the direction reversed.
        let reversed = abs(subsetChange) >= 0.1 && abs(fullChange) >= 0.1
            && (subsetChange > 0) != (fullChange > 0)
        return .init(title: card.title, currentLabel: currentGroup.label, comparisonLabel: comparisonGroup.label,
                     current: a, comparison: b, unit: evidence.unit, directionReversed: reversed)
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
