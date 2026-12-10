import XCTest
@testable import BADAN

final class HistoricalImportWiringRegressionTests: XCTestCase {
    @MainActor
    func testActualStartAndResumeUseSafeCancellationOnDetachedWalk() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("badan-history-wiring-\(UUID())")
        let suite = "badan.history-wiring.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let now = Date(timeIntervalSince1970: 1_783_000_000)
        let database = try Database(directory: directory, sensitiveKeyStore: InMemorySensitiveDatabaseKeyStore())
        let env = AppEnvironment(database: database, clock: FixedClock(now), historicalImportDefaults: defaults)
        let from = DayAttribution.addingDays(-75, to: now, tz: "UTC")
        let to = DayAttribution.addingDays(-5, to: now, tz: "UTC")
        let gate = DispatchSemaphore(value: 0)
        let first = try XCTUnwrap(env.startHistoricalImport(from: from, to: to, makeReader: {
            SyntheticHistoryReader(onRead: {
                Task { @MainActor in
                    env.cancelHistoricalImport()
                    gate.signal()
                }
                // A bounded synthetic provider wait, never a main-thread wait.
                _ = gate.wait(timeout: .now() + 5)
            })
        }))
        let cancelled = await first.value
        guard case .cancelled(let written) = cancelled else {
            return XCTFail("expected a cancellation after the first chunk, got \(cancelled)")
        }
        XCTAssertEqual(written, 1)
        XCTAssertNotNil(env.historicalImportStore.resumePoint())
        XCTAssertEqual(try database.main.query("SELECT COUNT(*) AS n FROM interval_records WHERE deleted_at IS NULL;").first?.int("n"), 1)
        // The task's UI completion is enqueued separately; allow it to mark the run done.
        for _ in 0..<100 where env.isHistoricalImportRunning { await Task.yield() }
        XCTAssertFalse(env.isHistoricalImportRunning)
        let cursor = try XCTUnwrap(env.historicalImportStore.completedThrough())
        XCTAssertGreaterThan(cursor, from)
        XCTAssertLessThan(cursor, to)
        let resumed = try XCTUnwrap(env.resumeHistoricalImport(makeReader: { SyntheticHistoryReader() }))
        let outcome = await resumed.value
        guard case .imported = outcome else { return XCTFail("resume did not import: \(outcome)") }
        XCTAssertNil(env.historicalImportStore.pending())
        XCTAssertGreaterThan(try database.main.query("SELECT COUNT(*) AS n FROM interval_records WHERE deleted_at IS NULL;").first?.int("n") ?? 0, 1)
    }
}

private struct SyntheticHistoryReader: HealthStorePort {
    var onRead: (() -> Void)? = nil
    func availability() -> HealthAvailability { .available }
    func sourceDescriptors() -> [SourceDescriptor] {
        [SourceDescriptor(id: "synthetic-history", displayName: "Synthetic history", type: .healthkit, priority: 0)]
    }
    func readSamples(_ range: HealthDateRange) -> [SampleDTO] { onRead?(); return [] }
    func readIntervals(_ range: HealthDateRange) -> [IntervalDTO] {
        [IntervalDTO(metricId: MetricID.steps, value: 5000, unit: "count", start: range.start,
            end: range.start.addingTimeInterval(1), tz: "UTC", aggregation: .sum,
            sourceId: "synthetic-history", externalId: "synthetic-\(range.start.epochMillis)")]
    }
    func readSessions(_ range: HealthDateRange) -> [SessionDTO] { [] }
}
