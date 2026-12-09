import Foundation
import XCTest
@testable import BADAN

final class KnowledgeDeckPreferencesTests: XCTestCase {
    func testPreferencesScopeAndSensitivePurge() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("badan-deck-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try Database(directory: directory, sensitiveKeyStore: InMemorySensitiveDatabaseKeyStore())
        let personalStore = KnowledgeDeckPreferenceStore(sensitive: database.sensitive, sampleData: false)
        let sampleStore = KnowledgeDeckPreferenceStore(sensitive: database.sensitive, sampleData: true)
        var preferences = KnowledgeDeckPreferences()
        preferences.enabledTopics = [.medication]
        preferences.hiddenTopics = [.breathing]
        preferences.interests = [.sleep]
        preferences.record(card("sleep-timing", .sleep), saved: true, at: Date(timeIntervalSince1970: 1_700_000_000),
                           day: "2023-11-14")
        preferences.save("sleep-timing")
        preferences.save("dose-timing")
        preferences.save("sleep-timing")

        XCTAssertEqual(preferences.savedCardIDs, ["sleep-timing", "dose-timing"])
        try personalStore.save(preferences)
        XCTAssertEqual(try personalStore.load(), preferences)
        XCTAssertEqual(try sampleStore.load(), KnowledgeDeckPreferences())

        var samplePreferences = KnowledgeDeckPreferences()
        samplePreferences.save("resting-pulse")
        try sampleStore.save(samplePreferences)
        preferences.unsave("dose-timing")
        try personalStore.save(preferences)
        XCTAssertEqual(try personalStore.load().savedCardIDs, ["sleep-timing"])
        XCTAssertEqual(try sampleStore.load(), samplePreferences)

        try database.purgeSensitiveNamespace()
        XCTAssertEqual(try personalStore.load(), KnowledgeDeckPreferences())
        XCTAssertEqual(try sampleStore.load(), KnowledgeDeckPreferences())
    }

    func testLegacyPreferencesKeepTopicsAndSavedCards() throws {
        let json = Data(#"{"enabledTopics":["medication"],"hiddenTopics":["breathing"],"savedCardIDs":["saved"]}"#.utf8)
        let preferences = try JSONDecoder().decode(KnowledgeDeckPreferences.self, from: json)
        XCTAssertEqual(preferences.enabledTopics, [.medication])
        XCTAssertEqual(preferences.hiddenTopics, [.breathing])
        XCTAssertEqual(preferences.savedCardIDs, ["saved"])
        XCTAssertTrue(preferences.interests.isEmpty)
        XCTAssertTrue(preferences.reviews.isEmpty)
    }

    func testLearningStartsTomorrowAndManualInterestsWorkImmediately() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let tomorrow = date.addingTimeInterval(86_400)
        let day = DayAttribution.localDayKey(date, tz: "UTC")
        let sleep = card("sleep", .sleep)
        let heart = card("heart", .heart)
        let candidates = [sleep, heart]
        var preferences = KnowledgeDeckPreferences()
        preferences.record(card("earlier-sleep-template", .sleep), saved: true, at: date, day: day)
        preferences.record(card("earlier-heart-template", .heart), saved: false, at: date, day: day)
        XCTAssertEqual(KnowledgeDeckRanking.ordered(candidates, preferences: preferences, date: date, timeZone: "UTC").first?.id, "heart")
        XCTAssertEqual(KnowledgeDeckRanking.ordered(candidates, preferences: preferences, date: tomorrow, timeZone: "UTC").first?.id, "sleep")

        preferences.interests = [.sleep]
        XCTAssertEqual(KnowledgeDeckRanking.ordered(candidates, preferences: preferences, date: date, timeZone: "UTC").first?.id, "sleep")
        preferences.save("earlier-sleep-template")
        preferences.resetLearning()
        XCTAssertEqual(preferences.interests, [.sleep])
        XCTAssertEqual(preferences.savedCardIDs, ["earlier-sleep-template"])
        XCTAssertTrue(preferences.reviews.isEmpty)
    }

    func testFirstSetKeepsUnseenTemplatesAndLimitsOneTopicsDominance() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let previous = date.addingTimeInterval(-7 * 86_400)
        let day = DayAttribution.localDayKey(previous, tz: "UTC")
        let familiar = (0..<8).map { index in
            card("familiar-\(index)", index < 4 ? .sleep : .heart, rank: index + 1)
        }
        let unseen = card("new-breathing-template", .breathing, rank: 99)
        var preferences = KnowledgeDeckPreferences()
        familiar.forEach { preferences.record($0, saved: true, at: previous, day: day) }

        let firstSet = KnowledgeDeckRanking.ordered(familiar + [unseen], preferences: preferences,
                                                   date: date, timeZone: "UTC").prefix(KnowledgeDeckRanking.pageSize)
        XCTAssertEqual(firstSet.last?.id, unseen.id)
        XCTAssertEqual(firstSet.filter { $0.topic == .sleep }.count, 2)
        XCTAssertEqual(firstSet.filter { $0.topic == .heart }.count, 2)
    }

    func testShowMoreRevealsAFullSetAfterReopeningOnTheSameDay() {
        XCTAssertEqual(KnowledgeDeckRanking.nextLimit(revealed: 5, reviewedToday: 15), 20)
        XCTAssertEqual(KnowledgeDeckRanking.nextLimit(revealed: 5, reviewedToday: 5), 10)
    }

    private func card(_ id: String, _ topic: KnowledgeTopic, rank: Int = 1) -> KnowledgeCard {
        let text = LocalizedString(en: id, ar: id)
        return KnowledgeCard(id: id, topic: topic, rank: rank, title: text, summary: text)
    }
}
