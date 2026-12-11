import Foundation
import XCTest
@testable import BADAN

/// Pre-merge builds of the did-you-know branch recorded `knowledge_deck_preferences` as sensitive
/// v10. Main's v10 adds `baselines.deleted_at` instead. These tests prove both kinds of database
/// reach the head schema with the table AND the column, and still open. Synthetic data only.
final class KnowledgeDeckMigrationTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("badan-deck-migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var headVersion: Int64 { Int64(Schema.sensitiveMigrations.map(\.version).max() ?? 0) }

    /// The sensitive schema exactly as a pre-merge did-you-know build left it: v1–v9 from main,
    /// then the branch's own v10 (the deck table), with no `baselines.deleted_at`.
    private func seedFeatureBranchV10(_ conn: SQLiteConnection) throws {
        try Database.migrate(conn, Schema.sensitiveMigrations.filter { $0.version <= 9 })
        try conn.transaction {
            try conn.execute("""
                CREATE TABLE knowledge_deck_preferences (
                  scope TEXT PRIMARY KEY,
                  preferences BLOB NOT NULL
                );
                """)
            try conn.run("INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?);",
                         [.int(10), .date(Date(timeIntervalSince1970: 1_765_000_000))])
        }
        try conn.execute("PRAGMA user_version = 10;")
    }

    private func columns(_ conn: SQLiteConnection, _ table: String) throws -> Set<String> {
        Set(try conn.query("PRAGMA table_info(\(table));").compactMap { $0.string("name") })
    }

    private func tableExists(_ conn: SQLiteConnection, _ name: String) throws -> Bool {
        !(try conn.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?;",
                         [.text(name)]).isEmpty)
    }

    func testFeatureBranchV10DatabaseMigratesToHeadWithTableAndColumn() throws {
        let conn = try SQLiteConnection(path: ":memory:")
        try seedFeatureBranchV10(conn)
        XCTAssertFalse(try columns(conn, "baselines").contains("deleted_at"), "fixture must lack main's v10 column")
        let saved = Data("{\"savedCardIDs\":[\"synthetic-card\"]}".utf8)
        try conn.run("INSERT INTO knowledge_deck_preferences (scope, preferences) VALUES (?, ?);",
                     [.text("sample"), .blob(saved)])

        try Database.migrate(conn, Schema.sensitiveMigrations)

        XCTAssertEqual(try conn.query("PRAGMA user_version;").first?.int("user_version"), headVersion)
        XCTAssertTrue(try tableExists(conn, "knowledge_deck_preferences"))
        XCTAssertTrue(try columns(conn, "baselines").contains("deleted_at"))
        XCTAssertEqual(try conn.query("SELECT preferences FROM knowledge_deck_preferences WHERE scope = 'sample';")
            .first?.data("preferences"), saved, "existing deck rows must survive the upgrade")

        // Idempotent: a second pass from a stale user_version changes nothing and does not throw.
        try conn.execute("PRAGMA user_version = 0;")
        try Database.migrate(conn, Schema.sensitiveMigrations)
        XCTAssertEqual(try conn.query("PRAGMA user_version;").first?.int("user_version"), headVersion)
    }

    func testFeatureBranchV10EncryptedFileOpensThroughDatabase() throws {
        let keyStore = InMemorySensitiveDatabaseKeyStore(Data(repeating: 0x5A, count: 32))
        let key = try XCTUnwrap(keyStore.key())
        let path = directory.appendingPathComponent(Database.sensitiveFilename).path
        let seed = try SQLiteConnection(path: path, key: key)
        try seedFeatureBranchV10(seed)
        seed.closeHandle()

        let database = try Database(directory: directory, sensitiveKeyStore: keyStore)

        XCTAssertEqual(try database.sensitive.query("PRAGMA user_version;").first?.int("user_version"), headVersion)
        XCTAssertTrue(try tableExists(database.sensitive, "knowledge_deck_preferences"))
        XCTAssertTrue(try columns(database.sensitive, "baselines").contains("deleted_at"))
        let store = KnowledgeDeckPreferenceStore(sensitive: database.sensitive, sampleData: true)
        var preferences = KnowledgeDeckPreferences()
        preferences.save("synthetic-card")
        try store.save(preferences)
        XCTAssertEqual(try store.load(), preferences)
    }

    func testFreshInstallHasTableAndColumnAtHead() throws {
        let database = try Database(directory: directory, sensitiveKeyStore: InMemorySensitiveDatabaseKeyStore())

        XCTAssertEqual(try database.sensitive.query("PRAGMA user_version;").first?.int("user_version"), headVersion)
        XCTAssertTrue(try tableExists(database.sensitive, "knowledge_deck_preferences"))
        XCTAssertTrue(try columns(database.sensitive, "baselines").contains("deleted_at"))
        XCTAssertEqual(try database.sensitive.query("SELECT MAX(version) AS v FROM schema_migrations;").first?.int("v"),
                       headVersion)
    }
}
