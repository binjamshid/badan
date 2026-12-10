import XCTest
@testable import BadanWatch

final class WatchSnapshotStoreTests: XCTestCase {
    var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("badan-watch-cache-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private static let sampleDto = AmbientSnapshotDto(
        generatedAt: Date(timeIntervalSince1970: 1_700_000_000), language: "en",
        readiness: RingSnapshot(score: 66, provisional: false), sentence: nil, sleep: nil,
        medsDue: nil, effort: EffortSnapshot(score: 33, provisional: true))

    func testWriteThenReadRoundTripsTheSnapshotAndReceivedAt() throws {
        let store = WatchSnapshotStore(overrideDirectory: directory)
        let receivedAt = Date(timeIntervalSince1970: 1_700_000_500)
        store.write(snapshot: Self.sampleDto, receivedAt: receivedAt)

        let readBack = try XCTUnwrap(store.read())
        XCTAssertEqual(readBack.snapshot, Self.sampleDto)
        XCTAssertEqual(readBack.receivedAt.timeIntervalSince1970, receivedAt.timeIntervalSince1970, accuracy: 0.001)
    }

    func testReadReturnsNilWhenNothingHasEverBeenWritten() {
        let store = WatchSnapshotStore(overrideDirectory: directory)
        XCTAssertNil(store.read())
    }

    func testASecondWriteOverwritesTheFirst() {
        let store = WatchSnapshotStore(overrideDirectory: directory)
        store.write(snapshot: Self.sampleDto, receivedAt: Date(timeIntervalSince1970: 100))
        let newer = AmbientSnapshotDto(
            generatedAt: Date(timeIntervalSince1970: 1_700_001_000), language: "ar",
            readiness: RingSnapshot(score: 90, provisional: false), sentence: nil, sleep: nil,
            medsDue: nil, effort: nil)
        store.write(snapshot: newer, receivedAt: Date(timeIntervalSince1970: 200))

        let readBack = store.read()
        XCTAssertEqual(readBack?.snapshot, newer)
        XCTAssertEqual(readBack?.receivedAt.timeIntervalSince1970, 200)
    }
    func testCacheReplacementAndLegacyReadVerifyBackupExclusion() throws {
        let store = WatchSnapshotStore(overrideDirectory: directory)
        var file = directory.appendingPathComponent("watch_snapshot_cache.json")
        store.write(snapshot: Self.sampleDto, receivedAt: Date(timeIntervalSince1970: 100))
        for target in [directory!, file] {
            XCTAssertEqual(try target.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try file.setResourceValues(values)
        store.write(snapshot: Self.sampleDto, receivedAt: Date(timeIntervalSince1970: 200))
        file.removeAllCachedResourceValues()
        XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        try file.setResourceValues(values)
        XCTAssertEqual(store.read()?.receivedAt.timeIntervalSince1970, 200)
        file.removeAllCachedResourceValues()
        XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

}
