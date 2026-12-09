import XCTest
@testable import BADAN

final class GeneralKnowledgeCatalogTests: XCTestCase {
    private let history = GeneralKnowledgeCards.History(
        now: Date(timeIntervalSince1970: 1_786_800_000), timeZone: "UTC",
        weekendLocale: Locale(identifier: "en_US")
    )

    func testCatalogEducationIsSourceLinkedAndCarriesNoUserEvidence() {
        let cards = KnowledgeCatalog.education
        XCTAssertGreaterThanOrEqual(cards.count, 12)
        XCTAssertEqual(Set(cards.map(\.id)).count, cards.count)
        XCTAssertTrue(cards.allSatisfy { $0.evidence == nil && $0.sourceURL?.scheme == "https" })
    }

    func testClockShiftAcrossMidnightWithNoChangeInSleepDuration() throws {
        let nights = (1...35).map { ago in
            night(ago, minutes: 420, onset: ago <= 7 ? 15 : -30, wake: ago <= 7 ? 435 : 390)
        }
        let cards = build(nights: nights)
        let clock = try XCTUnwrap(cards.first { $0.id == "general.sleep-onset-shift" })
        let evidence = try XCTUnwrap(clock.evidence)
        XCTAssertTrue(clock.summary.en.contains("45 minutes later"))
        XCTAssertEqual(evidence.current.median, 45)
        XCTAssertEqual(evidence.comparison.median, 0)
        XCTAssertFalse(cards.contains { $0.id == "general.sleep-duration" || $0.id == "general.sleep-end-shift" })
    }

    func testWeekendComparisonUsesOnlyObservedRegionalCalendarDays() throws {
        let nights = (1...42).map { ago in
            night(ago, minutes: history.isWeekend(day(ago)) ? 450 : 390)
        }
        let evidence = try XCTUnwrap(build(nights: nights)
            .first { $0.id == "general.weekend-sleep-duration" }?.evidence)
        XCTAssertEqual(evidence.current.median, 450)
        XCTAssertEqual(evidence.comparison.median, 390)
        XCTAssertTrue(evidence.current.points.allSatisfy { history.isWeekend($0.date) })
        XCTAssertTrue(evidence.comparison.points.allSatisfy { !history.isWeekend($0.date) })

        let weekendsOnly = nights.filter { history.isWeekend($0.day) }
        XCTAssertFalse(build(nights: weekendsOnly).contains { $0.id == "general.weekend-sleep-duration" })
    }

    func testDistanceUsesKilometersAndKeepsMissingDaysOut() throws {
        let rows = (1...35).filter { $0 != 5 }.map {
            daily(MetricID.distance, at: day($0), value: $0 <= 7 ? 7_600 : 6_000, unit: "m")
        }
        let card = try XCTUnwrap(build(intervals: [MetricID.distance: rows])
            .first { $0.id == "general.walk-run-distance" })
        let evidence = try XCTUnwrap(card.evidence)
        XCTAssertTrue(card.summary.en.contains("1.6 km more"))
        XCTAssertEqual(evidence.current.points.count, 6)
        XCTAssertEqual(evidence.current.median, 7.6)
        XCTAssertEqual(evidence.comparison.median, 6)
    }

    func testMatchedStepsBeforeSleepIsSuppressedWhenMovementTopicIsHidden() throws {
        let nights = (1...42).map { ago in
            night(ago, minutes: ago <= 14 ? 420 : ago <= 28 ? 360 : 390)
        }
        let steps = (1...42).map { ago in
            daily(MetricID.steps, at: day(ago + 1),
                  value: ago <= 14 ? 9_000 : ago <= 28 ? 5_000 : 7_000, unit: "count")
        }
        let input = [MetricID.steps: steps]
        let id = "general.steps-and-following-sleep"
        let comparison = try XCTUnwrap(build(nights: nights, intervals: input).first { $0.id == id })
        let evidence = try XCTUnwrap(comparison.evidence)
        XCTAssertEqual(evidence.current.median, 360)
        XCTAssertEqual(evidence.comparison.median, 420)
        XCTAssertTrue(comparison.summary.en.contains("60 minutes shorter"))
        XCTAssertFalse(comparison.isVisible(hiding: [.movement]))
        XCTAssertFalse(build(nights: nights, intervals: input, hidden: [.movement]).contains { $0.id == id })
    }

    func testWorkoutSleepComparisonRejectsLateWorkoutsEndingAfterSleepStarts() throws {
        let nights = (1...42).map { ago in
            night(ago, minutes: ago <= 14 ? 420 : ago <= 28 ? 360 : 390, withSession: true)
        }
        let id = "general.workout-time-and-sleep"
        let early = (1...42).map { ago in workout(ago + 1, hour: 12, minutes: workoutMinutes(ago)) }
        let late = (1...42).map { ago in workout(ago + 1, hour: 22, minutes: workoutMinutes(ago)) }
        let card = try XCTUnwrap(build(nights: nights, workouts: early).first { $0.id == id })
        XCTAssertTrue(card.summary.en.contains("60 minutes shorter"))
        XCTAssertFalse(build(nights: nights, workouts: late).contains { $0.id == id })
    }

    private func workoutMinutes(_ ago: Int) -> Double {
        ago <= 14 ? 65 : ago <= 28 ? 20 : 40
    }

    private func build(nights: [GeneralKnowledgeCards.Night] = [], intervals: [String: [IntervalRecord]] = [:],
                       hidden: Set<KnowledgeTopic> = [], workouts: [Session] = []) -> [KnowledgeCard] {
        GeneralKnowledgeCards.build(history: history, nights: nights, intervals: intervals,
                                    sourceNames: [:], hiddenTopics: hidden, workouts: workouts)
    }

    private func day(_ ago: Int) -> Date {
        DayAttribution.addingDays(-ago, to: history.today, tz: history.timeZone)
    }

    private func night(_ ago: Int, minutes: Double, onset: Double = -150, wake: Double = 420,
                       withSession: Bool = false) -> GeneralKnowledgeCards.Night {
        let date = day(ago)
        let source = provenance(date)
        let start = date.addingTimeInterval(onset * 60)
        let end = date.addingTimeInterval(wake * 60)
        let sessions = withSession
            ? [Session(id: "sleep-\(ago)", kind: .sleepPrimary, startAt: start, endAt: end, tzId: history.timeZone,
                       detail: .init(timeAsleepSeconds: minutes * 60), provenance: source,
                       updatedAt: end, originDeviceId: "watch")] : []
        return .init(day: date, source: .init(source), minutes: minutes, onset: onset, waking: wake,
                     awake: nil, sessions: sessions)
    }

    private func workout(_ ago: Int, hour: Double, minutes: Double) -> Session {
        let start = day(ago).addingTimeInterval(hour * 3_600)
        let end = start.addingTimeInterval(minutes * 60)
        return .init(id: "workout-\(ago)", kind: .workout, startAt: start, endAt: end, tzId: history.timeZone,
                     provenance: provenance(start), updatedAt: end, originDeviceId: "watch")
    }

    private func daily(_ metric: String, at start: Date, value: Double, unit: String) -> IntervalRecord {
        .init(id: "\(metric)-\(start.timeIntervalSince1970)", metricId: metric, value: value, unit: unit,
              startAt: start, endAt: start.addingTimeInterval(86_400), tzId: history.timeZone, aggregation: .sum,
              provenance: provenance(start), updatedAt: start, originDeviceId: "watch")
    }

    private func provenance(_ date: Date) -> Provenance {
        .init(sourceId: "watch", deviceId: "watch", ingestionPath: .platformStore, measuredAt: date,
              measuredTimezone: history.timeZone, recordedAt: date, ingestedAt: date)
    }
}
