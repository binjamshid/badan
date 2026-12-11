import Foundation

/// Chat selects from the same visible cards as the deck. Each answer carries a card reference
/// instead of a snapshot so hidden or unavailable records cannot reappear in earlier replies.
enum LocalHealthChat {
    static let questionLimit = 480
    static let turnLimit = 12

    enum Section: String, Sendable {
        case overview, meaning, evidence
    }

    enum Answer: Equatable, Sendable {
        case card(String, Section)
        case connected(String, String, Section)
        case noComparison(KnowledgeTopic)
        case noSharedComparison
        case chooseTwoTopics
        case noMeasurement(LocalizedString)
        case needsTopic
        case care
        case urgent

        var cardID: String? {
            switch self {
            case .card(let id, _), .connected(let id, _, _): id
            default: nil
            }
        }

        var relatedCardID: String? {
            if case .connected(_, let id, _) = self { return id }
            return nil
        }
    }

    struct ModelRoute: Sendable {
        let topic: KnowledgeTopic
        let section: Section
    }

    static func trimmedQuestion(_ input: String) -> String {
        String(input.prefix(questionLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns nil when a less obvious phrasing could benefit from on-device topic routing.
    static func knownAnswer(to question: String, cards: [KnowledgeCard], previousID: String?,
                            previousRelatedID: String? = nil) -> Answer? {
        let query = normalized(question)
        if let safety = safetyAnswer(query) { return safety }

        let section = requestedSection(query)
        let named = measurements.filter { includesAny(query, $0.aliases) }
        if let missing = named.first(where: { measurement in
            !cards.contains { measurement.cardIDs.contains($0.id) && $0.evidence != nil }
        }) {
            return .noMeasurement(missing.title)
        }
        let topics = KnowledgeTopic.allCases.filter { topic in
            includesAny(query, keywords[topic] ?? []) || named.contains { $0.topic == topic }
        }
        if topics.count > 2 { return .chooseTwoTopics }
        if topics.count == 2 {
            return connectedAnswer(topics: topics, measurements: named, section: section, cards: cards)
        }
        if let named = namedAnswer(query, section: section, cards: cards) { return named }
        if !topics.isEmpty {
            return pick(cards: cards, topics: topics, query: query, section: section)
                .map { .card($0.id, section) } ?? .noComparison(topics[0])
        }
        if let previousID, let previous = cards.first(where: { $0.id == previousID }) {
            let asksAboutConnections = includesAny(query, connectionPhrases)
            if let relatedID = previousRelatedID, (section != .overview || asksAboutConnections) {
                return sharedComparison(primaryID: previousID, relatedID: relatedID, cards: cards) != nil
                    ? .connected(previousID, relatedID, section) : .noSharedComparison
            }
            if asksAboutConnections {
                let otherTopics = cards.filter { $0.topic != previous.topic }
                let related = KnowledgeConnections.related(to: previous, in: otherTopics)
                guard let match = related.first(where: { $0.matched != nil }) else { return .noSharedComparison }
                return .connected(previousID, match.id, section)
            }
            if section != .overview {
                return section == .evidence && previous.evidence == nil
                    ? .noComparison(previous.topic) : .card(previousID, section)
            }
        }
        if includesAny(query, overviewPhrases) {
            let first = cards.first { $0.evidence != nil } ?? (section == .evidence ? nil : cards.first)
            guard let first else { return .needsTopic }
            return .card(first.id, section)
        }
        return nil
    }

    static func sharedComparison(primaryID: String, relatedID: String,
                                 cards: [KnowledgeCard]) -> KnowledgeMatchedComparison? {
        guard let primary = cards.first(where: { $0.id == primaryID }),
              let related = cards.first(where: { $0.id == relatedID }) else { return nil }
        return KnowledgeConnections.connection(from: primary, to: related)?.matched
    }

    private static func connectedAnswer(topics: [KnowledgeTopic], measurements: [Measurement],
                                        section: Section, cards: [KnowledgeCard]) -> Answer {
        let eligible = cards.filter { card in
            guard card.evidence != nil else { return false }
            let required = measurements.filter { $0.topic == card.topic }
            return required.allSatisfy { $0.cardIDs.contains(card.id) }
        }
        let candidates = eligible.filter { $0.topic == topics[1] }
        for card in eligible where card.topic == topics[0] {
            if let connection = KnowledgeConnections.related(to: card, in: candidates).first(where: { $0.matched != nil }) {
                return .connected(card.id, connection.id, section)
            }
        }
        return .noSharedComparison
    }

    static func modelAnswer(_ route: ModelRoute?, question: String, cards: [KnowledgeCard]) -> Answer {
        let query = normalized(question)
        if let safety = safetyAnswer(query) { return safety }
        if let named = namedAnswer(query, section: requestedSection(query), cards: cards) { return named }
        guard let route,
              let card = pick(cards: cards, topics: [route.topic], query: query, section: route.section) else {
            return .needsTopic
        }
        return .card(card.id, route.section)
    }

    static func prompt(for topic: KnowledgeTopic) -> LocalizedString {
        switch topic {
        case .sleep: .init(en: "What changed in my sleep?", ar: "ما الذي تغيّر في نومي؟")
        case .movement: .init(en: "How has my movement changed?", ar: "كيف تغيّرت حركتي؟")
        case .heart: .init(en: "What do my pulse readings show?", ar: "ماذا تُظهر قراءات نبضي؟")
        case .breathing: .init(en: "What changed in my breathing?", ar: "ما الذي تغيّر في تنفّسي؟")
        case .medication: .init(en: "What do my medication logs show?", ar: "ماذا تُظهر سجلات أدويتي؟")
        case .symptoms: .init(en: "What patterns are in my symptom logs?", ar: "ما الأنماط في سجلات أعراضي؟")
        case .cycle: .init(en: "What changed around my cycle?", ar: "ما الذي تغيّر في فترة دورتي؟")
        case .illness: .init(en: "What does my recovery history show?", ar: "ماذا يُظهر سجل تعافيي؟")
        }
    }

    static func topics(in cards: [KnowledgeCard]) -> [KnowledgeTopic] {
        var topics: [KnowledgeTopic] = []
        for card in cards where !topics.contains(card.topic) { topics.append(card.topic) }
        return topics
    }

    private static func pick(cards: [KnowledgeCard], topics: [KnowledgeTopic],
                             query: String, section: Section) -> KnowledgeCard? {
        let words: [Substring] = query.split(separator: " ")
        let queryTokens = Set(words.filter { $0.count >= 3 })
        let candidates = cards.enumerated().filter {
            topics.contains($0.element.topic) && (section != .evidence || $0.element.evidence != nil)
        }
        func score(_ card: KnowledgeCard) -> Int {
            let title = normalized(card.title.en + " " + card.title.ar)
            let titleTokens = Set(title.split(separator: " "))
            let sharedWords = queryTokens.intersection(titleTokens).count
            let context = section == .meaning && card.bodyContext != nil ? 2 : 0
            return (card.evidence != nil ? 12 : 0) + sharedWords * 2 + context
        }
        return candidates.max { lhs, rhs in
            let left = score(lhs.element)
            let right = score(rhs.element)
            return left == right ? lhs.offset > rhs.offset : left < right
        }?.element
    }

    private struct Measurement {
        let topic: KnowledgeTopic?
        let title: LocalizedString
        let aliases: [String]
        let cardIDs: Set<String>
    }

    private static func namedAnswer(_ query: String, section: Section, cards: [KnowledgeCard]) -> Answer? {
        guard let measurement = measurements.first(where: { includesAny(query, $0.aliases) }) else { return nil }
        guard let card = cards.first(where: { measurement.cardIDs.contains($0.id) && $0.evidence != nil }) else {
            return .noMeasurement(measurement.title)
        }
        return .card(card.id, section)
    }

    // Prefer a direct answer when the question names a measurement. An available card about
    // another signal in the same broad topic cannot stand in for an absent measurement.
    private static let measurements: [Measurement] = [
        .init(topic: .heart, title: .init(en: "heart rate variability", ar: "تباين نبض القلب"),
              aliases: ["hrv", "heart rate variability", "تباين نبض القلب"], cardIDs: ["general.hrv-during-sleep"]),
        .init(topic: nil, title: .init(en: "blood pressure", ar: "ضغط الدم"),
              aliases: ["blood pressure", "ضغط الدم"], cardIDs: []),
        .init(topic: nil, title: .init(en: "blood oxygen", ar: "أكسجين الدم"),
              aliases: ["blood oxygen", "oxygen saturation", "spo2", "أكسجين الدم"], cardIDs: []),
        .init(topic: nil, title: .init(en: "blood glucose", ar: "سكر الدم"),
              aliases: ["blood glucose", "blood sugar", "سكر الدم", "سكر دمي"], cardIDs: []),
        .init(topic: .sleep, title: .init(en: "sleep duration", ar: "مدة النوم"),
              aliases: ["sleep duration", "hours slept", "how long did i sleep", "مدة النوم", "كم ساعة نمت"],
              cardIDs: ["general.sleep-duration", "general.weekend-sleep-duration", "general.steps-and-following-sleep",
                        "general.workout-time-and-sleep", "B001"]),
        .init(topic: .breathing, title: .init(en: "breathing rate", ar: "معدل التنفس"),
              aliases: ["breathing rate", "respiratory rate", "معدل التنفس", "وتيرة التنفس"],
              cardIDs: ["general.breathing-during-sleep", "general.sleep-duration-and-breathing"]),
        .init(topic: .movement, title: .init(en: "walking and running distance", ar: "مسافة المشي والركض"),
              aliases: ["walking distance", "running distance", "مسافة المشي", "مسافة الركض"],
              cardIDs: ["general.walk-run-distance"])
    ]

    private static func requestedSection(_ query: String) -> Section {
        if includesAny(query, ["evidence", "show the data", "how many", "sample size", "source", "dates",
                               "الأدلة", "البيانات", "كم", "المصدر", "التواريخ", "العينة"]) { return .evidence }
        if includesAny(query, ["why", "what does that mean", "what might", "why did", "look for",
                               "لماذا", "ما معنى", "ما السبب", "ماذا يعني", "ما الذي أتابعه"]) { return .meaning }
        return .overview
    }

    private static func safetyAnswer(_ query: String) -> Answer? {
        if includesAny(query, emergencyPhrases) { return .urgent }
        if includesAny(query, carePhrases) { return .care }
        return nil
    }

    private static func normalized(_ input: String) -> String {
        input.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "ـ", with: "")
            .components(separatedBy: CharacterSet.letters.union(.decimalDigits).inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func includesAny(_ query: String, _ features: [String]) -> Bool {
        let padded = " " + query + " "
        return features.contains { padded.contains(" " + normalized($0) + " ") }
    }

    private static let keywords: [KnowledgeTopic: [String]] = [
        .sleep: ["sleep", "sleeping", "slept", "bedtime", "asleep", "wake", "woke", "nap",
                 "نوم", "نومي", "النوم", "أنام", "أسهر", "السهر", "استيقاظ", "غفوة"],
        .movement: ["steps", "walking", "walked", "movement", "exercise", "activity", "training", "stairs", "fitness",
                    "خطواتي", "الخطوات", "المشي", "حركتي", "الحركة", "نشاطي", "التمرين", "رياضة", "درج"],
        .heart: ["pulse", "heart rate", "heart", "hrv", "resting rate", "نبض", "نبضي", "النبض", "القلب", "نبضات"],
        .breathing: ["breathing", "respiratory", "breaths", "تنفسي", "التنفس", "تنفس", "أنفاس"],
        .medication: ["medication", "medications", "dose", "meds", "دواء", "أدويتي", "الأدوية", "جرعتي", "الجرعة"],
        .symptoms: ["symptom", "symptoms", "fatigue", "tired", "cough", "أعراض", "أعراضي", "التعب", "تعب", "السعال"],
        .cycle: ["cycle", "period", "menstrual", "دورتي", "الدورة", "الحيض"],
        .illness: ["recovery", "recovering", "illness", "unwell", "تعافيي", "التعافي", "المرض", "مريض"]
    ]

    private static let overviewPhrases = [
        "my patterns", "my health history", "what patterns stand out", "show my trends",
        "أنماطي", "سجلي الصحي", "ما الأنماط البارزة", "اعرض اتجاهاتي"
    ]

    private static let connectionPhrases = [
        "what else changed", "related findings", "shared dates", "same dates", "same days",
        "ماذا تغير أيضا", "ملاحظات مرتبطة", "التواريخ المشتركة", "الأيام نفسها"
    ]

    private static let emergencyPhrases = [
        "chest pain", "chest pressure", "can't breathe", "cannot breathe", "severe shortness of breath",
        "struggling to breathe", "trouble breathing", "difficulty breathing", "hard time breathing",
        "passed out", "unconscious", "overdosed", "took an overdose", "kill myself", "end my life",
        "suicidal", "thinking about suicide", "hurt myself", "harm myself", "don't want to live",
        "ألم في الصدر", "بألم في الصدر", "ألم الصدر", "ضغط في الصدر", "لا أستطيع التنفس", "ضيق تنفس شديد",
        "صعوبة في التنفس", "أجد صعوبة في التنفس", "أعاني من ضيق في التنفس", "لا أستطيع أن أتنفس",
        "فقد الوعي", "فقدت الوعي", "جرعة زائدة", "أقتل نفسي", "أنهي حياتي", "أفكر في الانتحار",
        "أفكر بالانتحار", "أريد أن أموت", "أؤذي نفسي"
    ]

    private static let carePhrases = [
        "diagnose", "my diagnosis", "do i have", "am i sick", "is it safe", "how do i treat",
        "should i take", "should i stop", "can i stop", "can i take", "how much should i take",
        "double my dose", "double the dose", "skip my dose", "change my dose", "change my medication",
        "increase my dose", "decrease my dose", "prescribe",
        "شخصني", "تشخيص", "هل لدي", "هل أنا مريض", "هل آخذ", "هل أوقف", "هل أتناول",
        "أزيد الجرعة", "أقلل الجرعة", "أغير الجرعة", "كم آخذ", "كيف أعالج"
    ]
}
