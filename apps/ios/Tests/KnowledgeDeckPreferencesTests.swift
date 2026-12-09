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
}
