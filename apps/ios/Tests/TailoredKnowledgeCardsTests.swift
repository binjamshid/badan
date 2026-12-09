import XCTest
@testable import BADAN

@MainActor
final class TailoredKnowledgeCardsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_057_600)
    private let tz = "UTC"
    private let sourceId = "knowledge-fixture-source"
    private let device = "knowledge-fixture-device"

    func testMedicationUsesConfirmedSameRegimenSlotsAndMatchedWeekdays() throws {
        let env = try makeEnvironment()
        let regimen = "fixture-single-daily-regimen"
        try env.logging.upsertRegimen(MedicationRegimen(
            id: regimen, name: "Fixture", schedule: .daily(times: ["14:00"]),
            startedAt: day(-90), updatedAt: day(-90), originDeviceId: device
        ))

        for age in 3...30 {
            let late = age <= 16
            let slot = day(-age).addingTimeInterval(14 * 3_600)
            let occurred = slot.addingTimeInterval(late ? 2 * 3_600 : 10 * 60)
            try env.logging.insertAdherence(AdherenceEvent(
                id: "dose-\(age)", regimenId: regimen, kind: .taken, scheduledFor: slot,
                occurredAt: occurred, tzId: tz, updatedAt: occurred, originDeviceId: device
            ))
            try insertNight(env, evening: day(-age), asleepMinutes: late ? 370 : 420)
        }

        // A duplicate's skipped status conflicts with the confirmation for its scheduled day.
        // Exclude the day before pairing rather than choosing a status or counting it twice.
        let ambiguous = day(-4).addingTimeInterval(14 * 3_600)
        try env.logging.insertAdherence(AdherenceEvent(
            id: "conflicting-dose-4", regimenId: regimen, kind: .skipped, scheduledFor: ambiguous,
            occurredAt: ambiguous, tzId: tz, updatedAt: ambiguous, originDeviceId: device
        ))

        let cards = try load(env, topics: [.medication])
        let evidence = try XCTUnwrap(cards.first(where: { $0.id == "B001" })?.evidence)
        XCTAssertEqual(evidence.current.points.count, 13)
        XCTAssertEqual(evidence.current.median, 370)
        XCTAssertEqual(evidence.comparison.median, 420)
        XCTAssertEqual(evidence.confidence, .moderate)
        XCTAssertEqual(evidence.timeZoneID, tz)
        XCTAssertEqual(evidence.regimenLabel, "Fixture")
        XCTAssertTrue(cards.contains { $0.id == "B007" })
        XCTAssertTrue(try load(env, topics: []).isEmpty)
        env.update { $0.hiddenMetricIds = [MetricID.timeAsleep] }
        XCTAssertEqual(try load(env, topics: [.medication]).map(\.id), ["B007"])
        env.update { $0.sensitiveModulesEnabled = false }
        XCTAssertTrue(try load(env, topics: [.medication]).isEmpty)
    }

    func testCoughRequiresExplicitRatingsAndComparableSleepStages() throws {
        let env = try makeEnvironment()
        for age in 2...19 {
            let high = age < 8
            let evening = day(-age)
            try insertNight(env, evening: evening, asleepMinutes: 420, awakeMinutes: high ? 55 : 20)
            guard age < 14 else { continue }
            let time = evening.addingTimeInterval(23 * 3_600)
            try env.logging.insertSymptom(SymptomEntry(
                id: "cough-\(age)", symptomId: "cough", severity: high ? 6 : 1, occurredAt: time,
                tzId: tz, updatedAt: time, originDeviceId: device
            ))
        }
        let cards = try load(env, topics: [.symptoms])
        let evidence = try XCTUnwrap(cards.first?.evidence)
        XCTAssertEqual(cards.map(\.id), ["B004"])
        XCTAssertEqual(evidence.current.points.count, 6)
        XCTAssertEqual(evidence.comparison.points.count, 6)
        XCTAssertEqual(evidence.current.median, 55)
        XCTAssertEqual(evidence.comparison.median, 20)
    }

    func testIllnessUsesClosedDeclarationAndExcludesOtherContexts() throws {
        let env = try makeEnvironment()
        for offset in -42 ... -1 {
            try insertPulse(env, at: day(offset), value: (-12 ... -6).contains(offset) ? 72 : 65)
        }
        try insertStatus(env, kind: .illness, start: day(-12), end: day(-5))
        try insertStatus(env, kind: .travel, start: day(-8), end: day(-7))
        try insertStatus(env, kind: .illness, start: day(-2), end: nil)
        let evidence = try XCTUnwrap(try load(env, topics: [.illness]).first?.evidence)
        XCTAssertEqual(evidence.current.points.count, 6)
        XCTAssertEqual(evidence.comparison.points.count, 6)
        XCTAssertEqual(evidence.current.median, 72)
        XCTAssertEqual(evidence.comparison.median, 65)
    }

    func testCycleRequiresSeparateConsentAndUsesOneObservationPerWindow() throws {
        let env = try makeEnvironment()
        let store = CycleRecordRepository(sensitive: env.database.sensitive)
        for offset in [-78, -50, -22] {
            let start = day(offset)
            let id = "fixture-period-\(offset)"
            try store.insertRecord(CycleRecord(
                id: id, startAt: start, endAt: day(offset + 3), ongoing: false, originalId: id,
                provenance: provenance(at: start, path: .manual), updatedAt: start, originDeviceId: device
            ))
            for index in -3 ... -1 { try insertPulse(env, at: day(offset + index), value: 69) }
            for index in 4...6 { try insertPulse(env, at: day(offset + index), value: 64) }
        }
        XCTAssertTrue(try load(env, topics: [.cycle]).isEmpty)
        env.update { $0.cycleModuleEnabled = true }
        let evidence = try XCTUnwrap(try load(env, topics: [.cycle]).first?.evidence)
        XCTAssertEqual(evidence.current.points.count, 3)
        XCTAssertEqual(evidence.comparison.points.count, 3)
        XCTAssertEqual(evidence.current.median, 69)
        XCTAssertEqual(evidence.comparison.median, 64)
    }

    private func load(_ env: AppEnvironment, topics: Set<KnowledgeTopic>) throws -> [KnowledgeCard] {
        try TailoredKnowledgeCards.load(env, topics: topics, sampleMode: false)
    }

    private func makeEnvironment() throws -> AppEnvironment {
        let env = AppEnvironment(database: try Database.inMemoryFallback(), clock: FixedClock(now))
        env.update { $0.sensitiveModulesEnabled = true }
        try env.catalog.upsertSource(Source(id: sourceId, type: .healthkit, displayName: "Fixture Watch",
                                            updatedAt: now, originDeviceId: device))
        return env
    }

    private func day(_ offset: Int) -> Date {
        DayAttribution.addingDays(offset, to: DayAttribution.startOfDay(now, tz: tz), tz: tz)
    }

    private func provenance(at date: Date, path: IngestionPath = .platformStore) -> Provenance {
        Provenance(sourceId: sourceId, deviceId: device, ingestionPath: path, measuredAt: date, measuredTimezone: tz,
                   recordedAt: date, ingestedAt: date)
    }

    private func insertNight(
        _ env: AppEnvironment, evening: Date, asleepMinutes: Double, awakeMinutes: Double = 0
    ) throws {
        let start = evening.addingTimeInterval(22 * 3_600)
        let end = start.addingTimeInterval((asleepMinutes + awakeMinutes) * 60)
        _ = try env.measurements.upsertSession(Session(
            id: "fixture-sleep-\(start.timeIntervalSince1970)", kind: .sleepPrimary, startAt: start, endAt: end,
            tzId: tz, localNight: DayAttribution.localNight(sessionEnd: end, tz: tz),
            detail: SessionDetail(timeAsleepSeconds: asleepMinutes * 60,
                                  stageSummarySeconds: ["light": asleepMinutes * 60, "awake": awakeMinutes * 60]),
            provenance: provenance(at: start), updatedAt: end, originDeviceId: device
        ))
    }

    private func insertPulse(_ env: AppEnvironment, at date: Date, value: Double) throws {
        _ = try env.measurements.upsertIntervalRecord(IntervalRecord(
            id: "fixture-rhr-\(date.timeIntervalSince1970)", metricId: MetricID.restingHeartRate, value: value, unit: "bpm",
            startAt: date, endAt: date.addingTimeInterval(86_400), tzId: tz, aggregation: .mean,
            provenance: provenance(at: date), updatedAt: date, originDeviceId: device
        ))
    }

    private func insertStatus(_ env: AppEnvironment, kind: ContextStatusKind, start: Date, end: Date?) throws {
        try env.journal.upsertStatus(ContextStatus(
            id: "\(kind.rawValue)-\(start.timeIntervalSince1970)", statusId: kind.rawValue, startAt: start, endAt: end,
            tzId: tz, provenance: provenance(at: start, path: .manual), updatedAt: end ?? start, originDeviceId: device
        ))
    }
}
