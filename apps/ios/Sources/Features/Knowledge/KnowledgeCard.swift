import Foundation

enum KnowledgeTopic: String, CaseIterable, Codable, Identifiable, Sendable {
    case sleep, movement, heart, breathing, medication, symptoms, cycle, illness

    var id: String { rawValue }

    var isTailored: Bool {
        switch self {
        case .sleep, .movement, .heart, .breathing: false
        case .medication, .symptoms, .cycle, .illness: true
        }
    }

    var title: LocalizedString {
        switch self {
        case .sleep: .init(en: "Sleep", ar: "النوم")
        case .movement: .init(en: "Movement", ar: "الحركة")
        case .heart: .init(en: "Heart rate", ar: "نبض القلب")
        case .breathing: .init(en: "Breathing", ar: "التنفس")
        case .medication: .init(en: "Medication timing", ar: "توقيت الدواء")
        case .symptoms: .init(en: "Symptoms", ar: "الأعراض")
        case .cycle: .init(en: "Cycle", ar: "الدورة الشهرية")
        case .illness: .init(en: "Illness and recovery", ar: "المرض والتعافي")
        }
    }
}

enum KnowledgeConfidence: String, Sendable {
    case moderate, strong

    var title: LocalizedString {
        switch self {
        case .moderate: .init(en: "Moderate evidence", ar: "أدلة متوسطة")
        case .strong: .init(en: "Consistent evidence", ar: "أدلة متسقة")
        }
    }
}

struct KnowledgePoint: Sendable, Equatable {
    let date: Date
    let value: Double
}

struct KnowledgeGroup: Sendable {
    let label: LocalizedString
    let points: [KnowledgePoint]

    var median: Double? {
        let sorted = points.map(\.value).filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return sorted[middle - 1] / 2 + sorted[middle] / 2
        }
        return sorted[middle]
    }
}

struct KnowledgeEvidence: Sendable {
    let current: KnowledgeGroup
    let comparison: KnowledgeGroup
    let confidence: KnowledgeConfidence
    let unit: LocalizedString
    let source: LocalizedString
    let context: LocalizedString
    var timeZoneID: String? = nil
    var regimenLabel: String? = nil
}

struct KnowledgeCard: Identifiable, Sendable {
    /// Stable across reloads. A different rule or context should have a different ID.
    let id: String
    let topic: KnowledgeTopic
    let rank: Int
    let title: LocalizedString
    let summary: LocalizedString
    var evidence: KnowledgeEvidence? = nil
    var sourceURL: URL? = nil
    var bodyContext: KnowledgeBodyContext? = nil
    var dependentTopics: Set<KnowledgeTopic> = []

    func isVisible(hiding topics: Set<KnowledgeTopic>) -> Bool {
        guard !topics.contains(topic), topics.isDisjoint(with: dependentTopics) else { return false }
        switch id {
        case "general.pulse-after-short-sleep", "B001", "B004": return !topics.contains(.sleep)
        case "general.steps-and-pulse": return !topics.contains(.movement)
        case "B015", "B022": return !topics.contains(.heart)
        default: return true
        }
    }
}

enum KnowledgeComparison {
    /// Callers supply independent, matched observations and their meaningful-difference threshold.
    /// Confidence describes repeatability of the observed comparison, never a probability of cause.
    static func evidence(
        current: KnowledgeGroup,
        comparison: KnowledgeGroup,
        unit: LocalizedString,
        source: LocalizedString,
        context: LocalizedString,
        minimumPerGroup: Int = 5,
        strongPerGroup: Int = 12,
        timeZoneID: String? = nil,
        regimenLabel: String? = nil
    ) -> KnowledgeEvidence? {
        let current = normalized(current)
        let comparison = normalized(comparison)
        let minimum = max(2, minimumPerGroup)
        guard current.points.count >= minimum, comparison.points.count >= minimum,
              let currentMedian = current.median, let comparisonMedian = comparison.median else { return nil }
        let direction = currentMedian - comparisonMedian
        let confident = min(current.points.count, comparison.points.count) >= max(minimum, strongPerGroup)
            && direction != 0
            && repeats(current, comparison, direction: direction)
        return KnowledgeEvidence(current: current, comparison: comparison, confidence: confident ? .strong : .moderate,
                                 unit: unit, source: source, context: context, timeZoneID: timeZoneID,
                                 regimenLabel: regimenLabel)
    }

    private static func normalized(_ group: KnowledgeGroup) -> KnowledgeGroup {
        // A repeated timestamp in one group is ambiguous. Exclude every reading at that timestamp.
        let byDate = Dictionary(grouping: group.points.filter { $0.value.isFinite }, by: \.date)
        let points = byDate.values.compactMap { $0.count == 1 ? $0.first : nil }.sorted { $0.date < $1.date }
        return KnowledgeGroup(label: group.label, points: points)
    }

    private static func repeats(_ a: KnowledgeGroup, _ b: KnowledgeGroup, direction: Double) -> Bool {
        let halvesA = halves(a)
        let halvesB = halves(b)
        return zip(halvesA, halvesB).allSatisfy { first, second in
            guard let earlier = first.median, let later = second.median, earlier != later else { return false }
            return (earlier > later) == (direction > 0)
        }
    }

    private static func halves(_ group: KnowledgeGroup) -> [KnowledgeGroup] {
        let midpoint = group.points.count / 2
        return [KnowledgeGroup(label: group.label, points: Array(group.points.prefix(midpoint))),
                KnowledgeGroup(label: group.label, points: Array(group.points.dropFirst(midpoint)))]
    }
}
