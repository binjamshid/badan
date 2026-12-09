import XCTest
@testable import BADAN

final class LocalHealthChatTests: XCTestCase {
    func testEnglishAndArabicPromptsPreferRecordedEvidenceToEducation() {
        let cards = [card("sleep-education", topic: .sleep, title: "Sleep education"),
                     card("recorded-sleep", topic: .sleep, title: "Sleep timing", measured: true)]
        let prompt = LocalHealthChat.prompt(for: .sleep)
        for question in [prompt.en, prompt.ar] {
            XCTAssertEqual(LocalHealthChat.knownAnswer(to: question, cards: cards, previousID: nil),
                           .card("recorded-sleep", .overview))
        }
    }

    func testFollowUpUsesVisibleCardAndRetainsRequestedSection() {
        let cards = [card("card-a", topic: .sleep, title: "Sleep timing"),
                     card("card-b", topic: .movement, title: "Daily steps", measured: true)]
        XCTAssertEqual(LocalHealthChat.knownAnswer(to: "How many readings and what dates?",
            cards: cards, previousID: "card-b"), .card("card-b", .evidence))
        XCTAssertEqual(LocalHealthChat.knownAnswer(to: "What does that mean?",
            cards: cards, previousID: "card-b"), .card("card-b", .meaning))
        XCTAssertNil(LocalHealthChat.knownAnswer(to: "How many readings?",
            cards: cards, previousID: "removed-card"))
    }

    func testNamedMeasurementDoesNotSubstituteAnotherSignalOrEducation() {
        let title = LocalizedString(en: "heart rate variability", ar: "تباين نبض القلب")
        let pulse = card("general.resting-pulse", topic: .heart, title: "Resting pulse", measured: true)
        let hrv = card("general.hrv-during-sleep", topic: .heart, title: "Heart rate variability", measured: true)
        XCTAssertEqual(LocalHealthChat.knownAnswer(to: "Show the dates for my HRV", cards: [pulse], previousID: nil),
                       .noMeasurement(title))
        XCTAssertEqual(LocalHealthChat.knownAnswer(to: "Show the dates for my HRV", cards: [pulse, hrv], previousID: nil),
                       .card(hrv.id, .evidence))
        let education = card("education.sleep", topic: .sleep, title: "Sleep education")
        XCTAssertEqual(LocalHealthChat.knownAnswer(to: "Show the evidence for sleep",
                                                   cards: [education], previousID: nil), .noComparison(.sleep))
    }

    func testMedicalAndUrgentQuestionsNeverRouteToHealthCards() {
        let cards = [card("pulse", topic: .heart, title: "Resting pulse", measured: true)]
        XCTAssertEqual(LocalHealthChat.knownAnswer(to: "Should I stop this medication because of my pulse?",
            cards: cards, previousID: "pulse"), .care)
        XCTAssertEqual(LocalHealthChat.knownAnswer(to: "I have chest pain and my pulse is high",
            cards: cards, previousID: nil), .urgent)
        XCTAssertEqual(LocalHealthChat.knownAnswer(to: "أشعر بألم في الصدر", cards: cards, previousID: nil), .urgent)
        for question in ["I'm struggling to breathe", "I'm having trouble breathing", "I feel suicidal",
                         "أجد صعوبة في التنفس", "أفكر في الانتحار"] {
            XCTAssertEqual(LocalHealthChat.knownAnswer(to: question, cards: cards, previousID: "pulse"), .urgent)
        }
        XCTAssertEqual(LocalHealthChat.modelAnswer(.init(topic: .heart, section: .meaning),
            question: "Diagnose my heart condition", cards: cards), .care)
    }

    func testModelCanOnlySelectAnEligibleCardAndMissingTopicIsHonest() {
        let cards = [card("recorded-sleep", topic: .sleep, title: "Sleep timing", measured: true)]
        XCTAssertEqual(LocalHealthChat.modelAnswer(.init(topic: .sleep, section: .evidence),
            question: "Tell me about the window", cards: cards), .card("recorded-sleep", .evidence))
        XCTAssertEqual(LocalHealthChat.modelAnswer(.init(topic: .medication, section: .overview),
            question: "Tell me about that", cards: cards), .needsTopic)
        XCTAssertEqual(LocalHealthChat.knownAnswer(to: "What does my medication log show?",
            cards: cards, previousID: nil), .noComparison(.medication))
        XCTAssertNil(LocalHealthChat.knownAnswer(to: "Compare my finances", cards: cards, previousID: nil))
    }

    func testInputIsBoundedAndCardOrderBreaksTies() {
        let oversized = String(repeating: "ن", count: LocalHealthChat.questionLimit + 10)
        XCTAssertEqual(LocalHealthChat.trimmedQuestion(oversized).count, LocalHealthChat.questionLimit)
        XCTAssertEqual(LocalHealthChat.trimmedQuestion("  \n  "), "")
        let cards = [card("first", topic: .sleep, title: "Daily pattern"),
                     card("second", topic: .sleep, title: "Daily pattern")]
        XCTAssertEqual(LocalHealthChat.knownAnswer(to: "Tell me about my sleep", cards: cards, previousID: nil),
                       .card("first", .overview))
    }

    private func card(_ id: String, topic: KnowledgeTopic, title: String,
                      measured: Bool = false) -> KnowledgeCard {
        let copy = LocalizedString(en: title, ar: title)
        let evidence: KnowledgeEvidence? = measured ? .init(
            current: .init(label: copy, points: []), comparison: .init(label: copy, points: []),
            confidence: .moderate, unit: copy, source: copy, context: copy
        ) : nil
        return KnowledgeCard(id: id, topic: topic, rank: 1, title: copy, summary: copy, evidence: evidence)
    }
}
