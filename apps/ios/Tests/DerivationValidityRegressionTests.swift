import XCTest
@testable import BADAN

final class DerivationValidityRegressionTests: XCTestCase {
    private var directory: URL!
    private var database: Database!
    private var measurements: MeasurementRepository!
    private var derivation: DerivationRepository!
    private let tz = "UTC"
    private let clock = FixedClock(Date(timeIntervalSince1970: 1_783_000_000))

    override func setUpWithError() throws {
        clock.set(Date(timeIntervalSince1970: 1_783_000_000))
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("badan-validity-\(UUID())")
        database = try Database(directory: directory, sensitiveKeyStore: InMemorySensitiveDatabaseKeyStore())
        measurements = MeasurementRepository(database.main)
        derivation = DerivationRepository(database.main)
    }

    override func tearDownWithError() throws {
        measurements = nil; derivation = nil; database = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func day(_ offset: Int = 0) -> Date {
        DayAttribution.addingDays(offset, to: DayAttribution.startOfDay(clock.now(), tz: tz), tz: tz)
    }

    private func period(_ date: Date) -> String { DayAttribution.dayPeriodKey(date, tz: tz) }

    @discardableResult
    private func interval(_ metric: String, value: Double, at date: Date, batch: String? = nil) throws -> IntervalRecord {
        let row = IntervalRecord(id: ULID.newID(), metricId: metric, value: value,
            unit: MetricRegistry.shared.definitionOrFallback(metric).canonicalUnit,
            startAt: date, endAt: date.addingTimeInterval(1), tzId: tz, aggregation: .mean,
            provenance: Provenance(sourceId: "synthetic", ingestionPath: .platformStore,
                externalId: ULID.newID(), importBatchId: batch, measuredAt: date, measuredTimezone: tz,
                recordedAt: clock.now(), ingestedAt: clock.now()), updatedAt: clock.now(), originDeviceId: "test")
        try measurements.upsertIntervalRecord(row)
        return row
    }

    private func baseline(_ metric: String, center: Double) throws {
        try derivation.upsertBaseline(Baseline(id: ULID.newID(), metricId: metric,
            windowDays: 28, center: center, spread: 5, bandLow: center - 10, bandHigh: center + 10,
            nPoints: 28, provisional: true, algorithmVersion: BaselineSpec.defaultShared.algorithm.id,
            validFrom: clock.now(), computedAt: clock.now(), unit: MetricRegistry.shared.definitionOrFallback(metric).canonicalUnit))
    }

    @discardableResult
    private func derived(_ metric: String, value: Double, at date: Date, unit: String = "score_0_100") throws -> DerivedValue {
        let manifest = InputManifest(id: ULID.newID(), inputs: [.init(recordId: "synthetic", metricId: metric, value: value)])
        try derivation.insertManifest(manifest)
        let row = DerivedValue(id: ULID.newID(), metricId: metric, value: value, unit: unit,
            periodKey: period(date), confidence: 0.8, provisional: true,
            algorithmId: "synthetic", algorithmVersion: "1.0.0", inputManifestId: manifest.id,
            computedAt: clock.now(), updatedAt: clock.now(), originDeviceId: "test")
        try derivation.appendDerived(row)
        return row
    }

    @discardableResult
    private func night(at date: Date) throws -> Session {
        let end = date.addingTimeInterval(7 * 3600)
        let start = end.addingTimeInterval(-25200)
        let row = Session(id: ULID.newID(), kind: .sleepPrimary, startAt: start, endAt: end, tzId: tz,
            localNight: DayAttribution.localDayKey(date, tz: tz),
            detail: SessionDetail(timeAsleepSeconds: 25200, timeInBedSeconds: 25200),
            provenance: Provenance(sourceId: "synthetic", ingestionPath: .platformStore,
                externalId: ULID.newID(), measuredAt: start, measuredTimezone: tz,
                recordedAt: clock.now(), ingestedAt: clock.now()), updatedAt: clock.now(), originDeviceId: "test")
        try measurements.upsertSession(row)
        return row
    }

    private func delete(_ row: IntervalRecord) throws {
        try measurements.softDelete(table: "interval_records", metricId: row.metricId,
            externalId: try XCTUnwrap(row.provenance.externalId), sourceId: row.provenance.sourceId, updatedAt: clock.now())
    }

    private func coordinator() -> DerivationCoordinator {
        let baselines = BaselineEngine(derivation: derivation, measurements: measurements, registry: .shared, clock: clock, deviceId: "test")
        return DerivationCoordinator(baselines: baselines,
            sleep: SleepIntelligenceEngine(derivation: derivation, measurements: measurements, clock: clock, deviceId: "test"),
            readiness: ReadinessEngine(derivation: derivation, measurements: measurements, clock: clock, deviceId: "test"),
            effort: EffortEngine(derivation: derivation, measurements: measurements, registry: .shared, clock: clock, deviceId: "test"),
            stress: StressEngine(derivation: derivation, measurements: measurements, clock: clock, deviceId: "test"),
            mood: MoodEstimateWriter(derivation: derivation, measurements: measurements, clock: clock, deviceId: "test"))
    }

    func testWithdrawalKeepsAllRevisionsAndManifestsAndCanRecover() throws {
        let old = try derived(MetricID.readinessScore, value: 70, at: day())
        let newer = try derived(MetricID.readinessScore, value: 80, at: day())
        try derivation.invalidateDerived(metricId: MetricID.readinessScore, periodKey: period(day()), at: clock.now())
        XCTAssertNil(try derivation.latestDerived(metricId: MetricID.readinessScore, periodKey: period(day())))
        XCTAssertTrue(try derivation.latestDerivedSeries(metricId: MetricID.readinessScore).isEmpty)
        let history = try derivation.allDerived(metricId: MetricID.readinessScore)
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(Set(history.map(\.value)), [70, 80])
        XCTAssertTrue(history.allSatisfy { $0.deletedAt != nil })
        XCTAssertNotNil(try derivation.manifest(id: XCTUnwrap(old.inputManifestId)))
        XCTAssertNotNil(try derivation.manifest(id: XCTUnwrap(newer.inputManifestId)))
        let recovered = try derived(MetricID.readinessScore, value: 90, at: day())
        XCTAssertEqual(try derivation.latestDerived(metricId: MetricID.readinessScore, periodKey: period(day()))?.id, recovered.id)
        XCTAssertEqual(try derivation.allDerived(metricId: MetricID.readinessScore).count, 3)
    }

    func testReducedStepsAndEnergyNeverBecomeSleepEffortPoints() throws {
        try baseline(MetricID.timeAsleep, center: 25200)
        try night(at: day())
        let effort = EffortEngine(derivation: derivation, measurements: measurements, registry: .shared, clock: clock, deviceId: "test")
        let sleep = SleepIntelligenceEngine(derivation: derivation, measurements: measurements, clock: clock, deviceId: "test")
        let steps = try interval(MetricID.steps, value: 5000, at: day(-1))
        _ = try effort.computeDay(asOf: day(-1), tz: tz)
        try sleep.recompute(asOf: clock.now(), tz: tz)
        var need = try XCTUnwrap(try derivation.latestDerived(metricId: MetricID.sleepNeed, periodKey: period(day())))
        XCTAssertEqual(need.value, 25200, accuracy: 0.001)
        XCTAssertEqual(need.confidence ?? -1, 0.5, accuracy: 0.001)
        try delete(steps)
        try interval(MetricID.activeEnergy, value: 2000, at: day(-1))
        _ = try effort.computeDay(asOf: day(-1), tz: tz)
        try sleep.recompute(asOf: clock.now(), tz: tz)
        need = try XCTUnwrap(try derivation.latestDerived(metricId: MetricID.sleepNeed, periodKey: period(day())))
        XCTAssertEqual(need.value, 25200, accuracy: 0.001)
        XCTAssertEqual(need.confidence ?? -1, 0.5, accuracy: 0.001)
        clock.advance(by: 1)
        try derived(MetricID.effortDay, value: 10, at: day(-1))
        try sleep.recompute(asOf: clock.now(), tz: tz)
        need = try XCTUnwrap(try derivation.latestDerived(metricId: MetricID.sleepNeed, periodKey: period(day())))
        XCTAssertEqual(need.value, 25620, accuracy: 0.001)
        XCTAssertEqual(need.confidence ?? -1, 1, accuracy: 0.001)
    }

    func testOlderDayDeletionIsDrainedThroughProductionCoordinator() throws {
        let oldDay = day(-45)
        let steps = try interval(MetricID.steps, value: 5000, at: oldDay)
        let effort = EffortEngine(derivation: derivation, measurements: measurements, registry: .shared, clock: clock, deviceId: "test")
        _ = try effort.computeDay(asOf: oldDay, tz: tz)
        XCTAssertNotNil(try derivation.latestDerived(metricId: MetricID.effortDay, periodKey: period(oldDay)))
        try delete(steps)
        XCTAssertEqual(try derivation.pendingDirtyDays().map(\.key), [DayAttribution.localDayKey(oldDay, tz: tz)])
        try coordinator().recompute(asOf: clock.now(), tz: tz)
        XCTAssertNil(try derivation.latestDerived(metricId: MetricID.effortDay, periodKey: period(oldDay)))
        XCTAssertEqual(try derivation.allDerived(metricId: MetricID.effortDay).count, 1)
        XCTAssertTrue(try derivation.pendingDirtyDays().isEmpty)
    }

    func testDeletedSleepAndFailedReadinessAndStressGatesWithdrawCurrentRows() throws {
        try baseline(MetricID.timeAsleep, center: 25200)
        let session = try night(at: day())
        let sleep = SleepIntelligenceEngine(derivation: derivation, measurements: measurements, clock: clock, deviceId: "test")
        try sleep.recompute(asOf: clock.now(), tz: tz)
        XCTAssertNotNil(try derivation.latestDerived(metricId: MetricID.sleepScore, periodKey: period(day())))
        try measurements.softDelete(table: "sessions", metricId: nil, externalId: XCTUnwrap(session.provenance.externalId),
                                    sourceId: session.provenance.sourceId, updatedAt: clock.now())
        try derived(MetricID.readinessScore, value: 80, at: day())
        try derived(MetricID.stressDayTrend, value: 40, at: day())
        try coordinator().recompute(asOf: clock.now(), tz: tz)
        for metric in [MetricID.sleepNeed, MetricID.sleepPerformance, MetricID.sleepDebt, MetricID.sleepScore,
                       MetricID.readinessScore, MetricID.stressDayTrend, MetricID.moodEstimate] {
            XCTAssertNil(try derivation.latestDerived(metricId: metric, periodKey: period(day())), metric)
        }
        XCTAssertFalse(try derivation.allDerived(metricId: MetricID.sleepScore).isEmpty)
    }

    func testMoodUsesRequestedDayAndActualInputManifestRecords() throws {
        try baseline(MetricID.restingHeartRate, center: 60)
        let yesterdaySleep = try derived(MetricID.sleepScore, value: 80, at: day(-1))
        try derived(MetricID.sleepScore, value: 80, at: day())
        let yesterdayRHR = try interval(MetricID.restingHeartRate, value: 60, at: day(-1))
        let todayRHR = try interval(MetricID.restingHeartRate, value: 90, at: day())
        let writer = MoodEstimateWriter(derivation: derivation, measurements: measurements, clock: clock, deviceId: "test")
        XCTAssertTrue(try writer.compute(asOf: day(-1), tz: tz))
        let before = try XCTUnwrap(try derivation.latestDerived(metricId: MetricID.moodEstimate, periodKey: period(day(-1))))
        let manifest = try XCTUnwrap(try derivation.manifest(id: XCTUnwrap(before.inputManifestId)))
        XCTAssertEqual(Set(manifest.inputs.map(\.recordId)), [yesterdaySleep.id, yesterdayRHR.id])
        var changed = todayRHR; changed.value = 110; changed.updatedAt = clock.now()
        try measurements.upsertIntervalRecord(changed)
        XCTAssertFalse(try writer.compute(asOf: day(-1), tz: tz))
        XCTAssertEqual(try derivation.latestDerived(metricId: MetricID.moodEstimate, periodKey: period(day(-1)))?.value, before.value)
        try delete(todayRHR)
        XCTAssertFalse(try writer.compute(asOf: day(), tz: tz), "old RHR cannot satisfy today's two-input gate")
        XCTAssertNil(try derivation.latestDerived(metricId: MetricID.moodEstimate, periodKey: period(day())))
    }

    func testTombstoneQueueIsAtomicAndFailedScoringRetainsRetryMarker() throws {
        let row = try interval(MetricID.steps, value: 5000, at: day(-40))
        enum Failure: Error { case synthetic }
        XCTAssertThrowsError(try measurements.transaction {
            try delete(row)
            throw Failure.synthetic
        })
        XCTAssertTrue(try derivation.pendingDirtyDays().isEmpty)
        XCTAssertNotNil(try measurements.latestInterval(metricId: MetricID.steps))
        try delete(row)
        // Fail the real invalidation write after the tombstone has already committed.
        try database.main.execute("CREATE TRIGGER fail_withdraw BEFORE UPDATE OF deleted_at ON derived_values BEGIN SELECT RAISE(ABORT, 'synthetic failure'); END;")
        try derived(MetricID.effortDay, value: 5000, at: day(-40), unit: "count")
        XCTAssertThrowsError(try coordinator().recompute(asOf: clock.now(), tz: tz))
        XCTAssertFalse(try derivation.pendingDirtyDays().isEmpty)
        try database.main.execute("DROP TRIGGER fail_withdraw;")
        try coordinator().recompute(asOf: clock.now(), tz: tz)
        XCTAssertTrue(try derivation.pendingDirtyDays().isEmpty)
        XCTAssertNil(try derivation.latestDerived(metricId: MetricID.effortDay, periodKey: period(day(-40))))
    }

    func testImportUndoQueuesOlderDayAndRecomputeWithdrawsItsScore() throws {
        let batchId = "synthetic-batch"
        let batches = ImportBatchRepository(database.main)
        try batches.create(id: batchId, sourceKind: ImportBatch.appleHealthSourceKind, fileName: "synthetic.xml",
                           state: ImportBatch.stateCompleted, createdAt: clock.now())
        let oldDay = day(-60)
        try interval(MetricID.steps, value: 5000, at: oldDay, batch: batchId)
        let effort = EffortEngine(derivation: derivation, measurements: measurements, registry: .shared, clock: clock, deviceId: "test")
        _ = try effort.computeDay(asOf: oldDay, tz: tz)
        let result = try batches.undo(id: batchId, now: clock.now())
        XCTAssertEqual(result.removedIntervals, 1)
        XCTAssertEqual(try derivation.pendingDirtyDays().map(\.key), [DayAttribution.localDayKey(oldDay, tz: tz)])
        _ = try coordinator().backfill(from: oldDay, to: clock.now(), tz: tz)
        XCTAssertNil(try derivation.latestDerived(metricId: MetricID.effortDay, periodKey: period(oldDay)))
        XCTAssertFalse(try derivation.allDerived(metricId: MetricID.effortDay).isEmpty)
        XCTAssertTrue(try derivation.pendingDirtyDays().isEmpty)
    }

    func testNewDeletionAtSameTimestampCannotBeClearedByAnOlderSnapshot() throws {
        let first = try interval(MetricID.steps, value: 5000, at: day(-10))
        let second = try interval(MetricID.activeEnergy, value: 1000, at: day(-10))
        try delete(first)
        let captured = try XCTUnwrap(try derivation.pendingDirtyDays().first)
        try delete(second)
        try derivation.clearDirtyDay(captured.key, updatedAt: captured.updatedAt)
        let current = try XCTUnwrap(try derivation.pendingDirtyDays().first)
        XCTAssertEqual(current.key, captured.key)
        XCTAssertGreaterThan(current.updatedAt, captured.updatedAt)
    }

    func testDeletedOldNightRefreshesLaterConsistencyEvenWhenValueIsUnchanged() throws {
        var nights: [Session] = []
        for offset in -50 ... -41 { nights.append(try night(at: day(offset))) }
        let sleep = SleepIntelligenceEngine(derivation: derivation, measurements: measurements,
            clock: clock, deviceId: "test")
        try sleep.recompute(asOf: day(-40), tz: tz)
        let before = try XCTUnwrap(try derivation.latestDerived(metricId: MetricID.sleepConsistency,
            periodKey: period(day(-41))))
        let oldManifest = try XCTUnwrap(try derivation.manifest(id: XCTUnwrap(before.inputManifestId)))
        XCTAssertTrue(oldManifest.inputs.contains { $0.recordId == nights[0].id })
        try measurements.softDelete(table: "sessions", metricId: nil,
            externalId: try XCTUnwrap(nights[0].provenance.externalId), sourceId: "synthetic", updatedAt: clock.now())
        try coordinator().recompute(asOf: clock.now(), tz: tz)
        let after = try XCTUnwrap(try derivation.latestDerived(metricId: MetricID.sleepConsistency,
            periodKey: period(day(-41))))
        let newManifest = try XCTUnwrap(try derivation.manifest(id: XCTUnwrap(after.inputManifestId)))
        XCTAssertNotEqual(after.id, before.id)
        XCTAssertFalse(newManifest.inputs.contains { $0.recordId == nights[0].id })
        XCTAssertNotNil(try derivation.allDerived(metricId: MetricID.sleepConsistency).first { $0.id == before.id && $0.deletedAt != nil })
        XCTAssertTrue(try derivation.pendingDirtyDays().isEmpty)
    }

    func testDeletingAllPriorRHRSamplesWithdrawsEveryBandWhileTodayRemains() throws {
        let first = try interval(MetricID.restingHeartRate, value: 58, at: day(-2))
        let second = try interval(MetricID.restingHeartRate, value: 62, at: day(-1))
        let today = try interval(MetricID.restingHeartRate, value: 70, at: day())
        let baselines = BaselineEngine(derivation: derivation, measurements: measurements,
            registry: .shared, clock: clock, deviceId: "test")
        try baseline(MetricID.restingHeartRate, center: 59) // retained older revision must not resurrect
        try baselines.recompute(metricId: MetricID.restingHeartRate, asOf: clock.now(), tz: tz)
        XCTAssertNotNil(try derivation.latestBaseline(metricId: MetricID.restingHeartRate))
        try derived(MetricID.sleepPerformance, value: 90, at: day(), unit: "percent")
        try derived(MetricID.sleepScore, value: 80, at: day())
        let readiness = ReadinessEngine(derivation: derivation, measurements: measurements,
            clock: clock, deviceId: "test")
        let mood = MoodEstimateWriter(derivation: derivation, measurements: measurements,
            clock: clock, deviceId: "test")
        XCTAssertNotNil(try readiness.compute(asOf: clock.now(), tz: tz))
        XCTAssertTrue(try mood.compute(asOf: clock.now(), tz: tz))
        try delete(first); try delete(second)
        try coordinator().recompute(asOf: clock.now(), tz: tz)
        XCTAssertEqual(try measurements.latestInterval(metricId: MetricID.restingHeartRate)?.id, today.id)
        XCTAssertNil(try derivation.latestBaseline(metricId: MetricID.restingHeartRate))
        let bands = try database.main.query("SELECT * FROM baselines WHERE metric_id = ?;", [.text(MetricID.restingHeartRate)])
        XCTAssertGreaterThanOrEqual(bands.count, 2)
        XCTAssertTrue(bands.allSatisfy { $0.date("deleted_at") != nil })
        XCTAssertNil(try derivation.latestDerived(metricId: MetricID.readinessScore, periodKey: period(day())))
        XCTAssertNil(try derivation.latestDerived(metricId: MetricID.moodEstimate, periodKey: period(day())))
    }

    func testDirtyRepairDaysCoalesceAndReachLaterDependencyEvaluations() {
        let coordinator = coordinator()
        let key = DayAttribution.localDayKey(day(-45), tz: tz)
        let days = coordinator.deletionRepairDays([key, key], asOf: clock.now(), tz: tz)
        XCTAssertEqual(Set(days).count, days.count)
        XCTAssertTrue(days.contains(day(-40)))
        XCTAssertTrue(days.contains(day()))
        XCTAssertEqual(days.last, day())
    }

    func testVersion12SeedsExistingMainTombstonesAndRetainsRecords() throws {
        let connection = try SQLiteConnection(path: ":memory:")
        try Database.migrate(connection, Schema.mainMigrations.filter { $0.version <= 11 })
        var record = try interval(MetricID.steps, value: 5000, at: day(-45))
        record.deletedAt = clock.now()
        try MeasurementRepository(connection).upsertIntervalRecord(record)
        var session = try night(at: day(-44))
        session.deletedAt = clock.now()
        try MeasurementRepository(connection).upsertSession(session)
        try connection.run("INSERT INTO sources(id,type,display_name,status,updated_at,origin_device_id) VALUES ('fixture','healthkit','Fixture','active',1,'test');")
        try Database.migrate(connection, Schema.mainMigrations)
        let keys = try DerivationRepository(connection).pendingDirtyDays().map(\.key)
        for offset in -46 ... -43 {
            XCTAssertTrue(keys.contains(DayAttribution.localDayKey(day(offset), tz: tz)))
        }
        XCTAssertEqual(try connection.query("SELECT COUNT(*) AS n FROM interval_records;").first?.int("n"), 1)
        XCTAssertEqual(try connection.query("SELECT COUNT(*) AS n FROM sessions;").first?.int("n"), 1)
        XCTAssertEqual(try connection.query("SELECT COUNT(*) AS n FROM sources;").first?.int("n"), 1)
    }

    func testSensitiveVersion10BaselineEligibilityComputeWithdrawAndRecover() throws {
        let connection = try SQLiteConnection(path: ":memory:")
        try Database.migrate(connection, Schema.sensitiveMigrations.filter { $0.version <= 9 })
        try Database.migrate(connection, Schema.sensitiveMigrations)
        XCTAssertEqual(try connection.query("PRAGMA user_version;").first?.int("user_version"),
                       Int64(Schema.sensitiveMigrations.map(\.version).max() ?? 0))
        XCTAssertTrue(try connection.query("SELECT name FROM sqlite_master WHERE name = 'derivation_dirty_days';").isEmpty)
        let repository = DerivationRepository(connection)
        let sensitiveMeasurements = MeasurementRepository(connection)
        let engine = BaselineEngine(derivation: repository, measurements: sensitiveMeasurements,
            registry: .shared, clock: clock, deviceId: "test")
        var row = try interval(MetricID.restingHeartRate, value: 60, at: day(-1))
        try sensitiveMeasurements.upsertIntervalRecord(row)
        try engine.recompute(metricId: MetricID.restingHeartRate, asOf: clock.now(), tz: tz, context: "cycle:synthetic")
        let first = try XCTUnwrap(try repository.latestBaseline(metricId: MetricID.restingHeartRate, context: "cycle:synthetic"))
        row.deletedAt = clock.now()
        try sensitiveMeasurements.upsertIntervalRecord(row)
        try engine.recompute(metricId: MetricID.restingHeartRate, asOf: clock.now(), tz: tz, context: "cycle:synthetic")
        XCTAssertNil(try repository.latestBaseline(metricId: MetricID.restingHeartRate, context: "cycle:synthetic"))
        XCTAssertEqual(try connection.query("SELECT center FROM baselines WHERE id = ?;", [.text(first.id)]).first?.double("center"), first.center)
        row.deletedAt = nil
        try sensitiveMeasurements.upsertIntervalRecord(row)
        try engine.recompute(metricId: MetricID.restingHeartRate, asOf: clock.now(), tz: tz, context: "cycle:synthetic")
        let recovered = try XCTUnwrap(try repository.latestBaseline(metricId: MetricID.restingHeartRate, context: "cycle:synthetic"))
        XCTAssertNotEqual(first.id, recovered.id)
        XCTAssertEqual(try connection.query("SELECT COUNT(*) AS n FROM baselines;").first?.int("n"), 2)
    }

    func testPurgeIngestedDataClearsObsoleteDirtyMarkers() throws {
        let row = try interval(MetricID.steps, value: 5000, at: day(-40))
        try delete(row)
        XCTAssertFalse(try derivation.pendingDirtyDays().isEmpty)
        try database.purgeIngestedData()
        XCTAssertTrue(try derivation.pendingDirtyDays().isEmpty)
    }

    func testVersion12MigrationAddsEmptyQueueWithoutChangingMeasurements() throws {
        let connection = try SQLiteConnection(path: ":memory:")
        try Database.migrate(connection, Schema.mainMigrations.filter { $0.version <= 11 })
        try connection.run("INSERT INTO sources(id,type,display_name,status,updated_at,origin_device_id) VALUES ('fixture','healthkit','Fixture','active',1,'test');")
        try Database.migrate(connection, Schema.mainMigrations)
        XCTAssertEqual(try connection.query("SELECT COUNT(*) AS n FROM sources;").first?.int("n"), 1)
        XCTAssertEqual(try connection.query("SELECT COUNT(*) AS n FROM derivation_dirty_days;").first?.int("n"), 0)
        XCTAssertEqual(try connection.query("PRAGMA user_version;").first?.int("user_version"), 12)
    }
}
