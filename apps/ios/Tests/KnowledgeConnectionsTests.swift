import Foundation
import XCTest
@testable import BADAN

final class KnowledgeConnectionsTests: XCTestCase {
    func testLinksPrioritizeDistinctSignalsWithSharedDatesInBothGroups() {
        let sleep = card("sleep", topic: .sleep)
        let pulse = card("pulse", topic: .heart, rank: 2)
        let anotherPulse = card("other-pulse", topic: .heart, rank: 3)
        let movement = card("steps", topic: .movement, rank: 4)
        let sleepTiming = card("bedtime", topic: .sleep, rank: 1)

        let links = KnowledgeConnections.related(to: sleep, in: [sleepTiming, anotherPulse, sleep, movement, pulse])
        XCTAssertEqual(links.map(\.id), ["pulse", "steps", "bedtime"])
        XCTAssertEqual(links.first?.sharedDates, 10)
    }

    func testRejectsSharedBaselineReversedGroupsDifferentZonesAndPhaseWindows() {
        let sleep = card("sleep", topic: .sleep)
        let baselineOnly = card("baseline", topic: .heart, current: 21...25)
        let reversed = card("reversed", topic: .heart, current: 1...5, comparison: 11...15)
        let otherZone = card("other-zone", topic: .heart, zone: "Pacific/Honolulu")
        let phaseAnchors = card("B022", topic: .cycle, dependentTopics: [.sleep])

        XCTAssertTrue(KnowledgeConnections.related(
            to: sleep, in: [baselineOnly, reversed, otherZone, phaseAnchors]
        ).isEmpty)
    }

    func testMatchedComparisonUsesOnlySharedDatesAndSurfacesAReversedDirection() throws {
        let sleep = card("sleep", topic: .sleep, current: 11...19) { day in
            if day < 11 { return 50 }
            if day < 15 { return 10 }
            return day == 15 ? 20 : 80
        }
        let pulse = card("pulse", topic: .heart, current: 15...19)
        let link = try XCTUnwrap(KnowledgeConnections.connection(from: sleep, to: pulse))
        let matched = try XCTUnwrap(link.matched)

        XCTAssertEqual(link.sharedDates, 10)
        XCTAssertEqual(matched.primary.current, 80)
        XCTAssertEqual(matched.primary.comparison, 50)
        XCTAssertEqual(matched.related.current, 17)
        XCTAssertEqual(matched.related.comparison, 3)
        XCTAssertTrue(matched.primary.directionReversed)
        XCTAssertFalse(matched.related.directionReversed)
    }

    func testThinOverlapLinksTheCardsWithoutSummarizingMatchedReadings() throws {
        let sleep = card("sleep", topic: .sleep)
        let pulse = card("pulse", topic: .heart, current: 11...13)
        let link = try XCTUnwrap(KnowledgeConnections.connection(from: sleep, to: pulse))
        XCTAssertEqual(link.sharedDates, 8)
        XCTAssertNil(link.matched)
    }

    private func card(_ id: String, topic: KnowledgeTopic, rank: Int = 1,
                      current: ClosedRange<Int> = 11...15, comparison: ClosedRange<Int> = 1...5,
                      zone: String = "UTC", dependentTopics: Set<KnowledgeTopic> = [],
                      value: (Int) -> Double = { Double($0) }) -> KnowledgeCard {
        let title = LocalizedString(en: id, ar: id)
        func group(_ days: ClosedRange<Int>) -> KnowledgeGroup {
            let points = days.map { day in
                KnowledgePoint(date: Date(timeIntervalSince1970: Double(day) * 86_400), value: value(day))
            }
            return KnowledgeGroup(label: title, points: points)
        }
        let evidence = KnowledgeEvidence(current: group(current), comparison: group(comparison),
                                          confidence: .moderate, unit: title, source: title,
                                          context: title, timeZoneID: zone)
        return KnowledgeCard(id: id, topic: topic, rank: rank, title: title, summary: title,
                             evidence: evidence, dependentTopics: dependentTopics)
    }
}
