import XCTest
@testable import BADAN

final class GeneralKnowledgeCardsTests: XCTestCase {
    private let history = GeneralKnowledgeCards.History(now: Date(timeIntervalSince1970: 1_786_800_000),
                                                       timeZone: "UTC")
    private let watch = "watch"

    func testRestingPulseUsesOnlyCompleteWindowsAndShowsBothDirections() throws {
        for delta in [5.0, -5.0] {
            var rows = (1...35).map { ago in
                reading(metric: MetricID.restingHeartRate, daysAgo: ago, value: ago <= 7 ? 60 + delta : 60)
            }
            // A current-day reading, even if written, is outside the finished seven days.
            rows.append(reading(metric: MetricID.restingHeartRate, daysAgo: 0, value: 150))
            let card = try XCTUnwrap(restingPulse(rows))
            let evidence = try XCTUnwrap(card.evidence)
            XCTAssertEqual(card.summary.en.contains(delta > 0 ? "higher" : "lower"), true)
            XCTAssertEqual(evidence.current.median, 60 + delta)
            XCTAssertEqual(evidence.comparison.median, 60)
            XCTAssertEqual(evidence.current.points.count, 7)
            XCTAssertEqual(evidence.comparison.points.count, 28)
            XCTAssertEqual(evidence.confidence, .strong)
            XCTAssertEqual(evidence.source.en, "Test Watch")
            let shuffled = try XCTUnwrap(restingPulse(Array(rows.reversed())))
            XCTAssertEqual(shuffled.summary, card.summary)
            XCTAssertEqual(shuffled.evidence?.current.points, evidence.current.points)
        }
    }

    func testRestingPulseSuppressesDeviceChangesAndSmallDifferences() {
        let replacement = (1...35).map { ago in
            reading(metric: MetricID.restingHeartRate, daysAgo: ago, value: ago <= 7 ? 68 : 60,
                    device: ago <= 7 ? "replacement" : watch)
        }
        XCTAssertNil(restingPulse(replacement))

        let similar = (1...35).map { ago in
            reading(metric: MetricID.restingHeartRate, daysAgo: ago, value: ago <= 7 ? 61 : 60)
        }
        XCTAssertNil(restingPulse(similar))
    }

    func testPartialDailyStepTotalsCannotCreateATrend() {
        let rows = (1...35).map { ago in
            reading(metric: MetricID.steps, daysAgo: ago, value: ago <= 7 ? 1000 : 6000,
                    hours: ago <= 7 ? 6 : 24)
        }
        let cards = GeneralKnowledgeCards.build(history: history, nights: [],
                                                intervals: [MetricID.steps: rows], sourceNames: [:])
        XCTAssertFalse(cards.contains { $0.id == "general.recorded-steps" })
    }

    func testAwakeTimeRequiresExplicitCoveredStages() throws {
        let afterSixHours = 6.0 * 3600
        let sleep = stage(.light, 0, 3600, seq: 0)
        let awake = stage(.awake, 3600, 3900, seq: 1)
        let remaining = stage(.rem, 3900, afterSixHours, seq: 2)
        XCTAssertEqual(GeneralKnowledgeCards.coveredAwakeMinutes([remaining, awake, sleep]), 5)

        let majorGap = stage(.rem, 4 * 3600, afterSixHours, seq: 2)
        XCTAssertNil(GeneralKnowledgeCards.coveredAwakeMinutes([sleep, majorGap]))
        let conflicting = stage(.awake, 3900, 3950, seq: 3)
        XCTAssertNil(GeneralKnowledgeCards.coveredAwakeMinutes([sleep, awake, remaining, conflicting]))
    }

    func testNightUsesStageTimingWithinSessionAndOmitsOverlappingSessions() throws {
        let day = self.day(1)
        let start = day.addingTimeInterval(-7200)
        let asleep = day.addingTimeInterval(-3600)
        let wake = day.addingTimeInterval(6 * 3600)
        let end = wake.addingTimeInterval(1800)
        let source = provenance(at: start, device: watch)
        let session = Session(id: "one", kind: .sleepPrimary, startAt: start, endAt: end,
                              tzId: "UTC", detail: .init(timeAsleepSeconds: 7 * 3600),
                              provenance: source, updatedAt: end, originDeviceId: watch)
        let explicit = SessionStage(sessionId: session.id, seq: 0, stage: .light, startAt: asleep, endAt: wake)
        let night = try XCTUnwrap(GeneralKnowledgeCards.nights(from: [session],
                                                               stages: [session.id: [explicit]], history: history).first)
        XCTAssertEqual(night.onset, -60)
        XCTAssertEqual(night.waking, 360)
        XCTAssertEqual(night.minutes, 420)

        var overlapping = session
        overlapping.id = "two"
        XCTAssertTrue(GeneralKnowledgeCards.nights(from: [session, overlapping], stages: [:], history: history).isEmpty)
    }

    private func restingPulse(_ rows: [IntervalRecord]) -> KnowledgeCard? {
        GeneralKnowledgeCards.build(history: history, nights: [],
                                    intervals: [MetricID.restingHeartRate: rows], sourceNames: [watch: "Test Watch"])
            .first { $0.id == "general.resting-pulse" }
    }

    private func day(_ ago: Int) -> Date {
        DayAttribution.addingDays(-ago, to: history.today, tz: history.timeZone)
    }

    private func reading(metric: String, daysAgo: Int, value: Double, device: String = "watch",
                         hours: Double = 24) -> IntervalRecord {
        let start = day(daysAgo)
        let steps = metric == MetricID.steps
        return IntervalRecord(id: "\(metric)-\(daysAgo)", metricId: metric, value: value,
                              unit: steps ? "count" : "bpm", startAt: start,
                              endAt: start.addingTimeInterval(hours * 3600), tzId: history.timeZone,
                              aggregation: steps ? .sum : .mean, provenance: provenance(at: start, device: device),
                              updatedAt: start, originDeviceId: device)
    }

    private func provenance(at date: Date, device: String) -> Provenance {
        Provenance(sourceId: watch, deviceId: device, ingestionPath: .platformStore, measuredAt: date,
                   measuredTimezone: history.timeZone, recordedAt: date, ingestedAt: date)
    }

    private func stage(_ kind: SleepStage, _ start: Double, _ end: Double, seq: Int) -> SessionStage {
        SessionStage(sessionId: "test", seq: seq, stage: kind,
                     startAt: history.today.addingTimeInterval(start), endAt: history.today.addingTimeInterval(end))
    }
}
