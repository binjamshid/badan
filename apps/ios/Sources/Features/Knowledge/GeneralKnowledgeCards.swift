import Foundation

/// Builds general cards from Badan's canonical records. Each comparison uses one reading per
/// calendar day or night and keeps the source, device, and sample-data status fixed.
enum GeneralKnowledgeCards {
    @MainActor
    static func load(_ env: AppEnvironment, tailored: [KnowledgeCard] = [],
                     includeFatigue: Bool = false, hiddenTopics: Set<KnowledgeTopic> = []) throws -> [KnowledgeCard] {
        let history = History(now: env.now(), timeZone: TimeZone.current.identifier)
        let sampleMode = SeedController.isDemoDataActive
        let hidden = Set(env.profile.hiddenMetricIds)
        let catalog = try env.catalog.sources()
        let hiddenSources = Set(catalog.filter { $0.status == .hidden }.map(\.id))
        let names = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0.displayName) })
        let sleepVisible = !hidden.contains(MetricID.timeAsleep) && !hiddenTopics.contains(.sleep)
        let sessions = try sleepVisible
            ? env.measurements.sessions(kind: .sleepPrimary, from: history.readStart, to: history.today)
            : []
        let eligibleSessions = sessions.filter { session in
            isUsable(session.provenance, sampleMode: sampleMode, hiddenSources: hiddenSources)
                && history.isLocal(session.tzId) && history.contains(session.endAt)
        }
        let stages = try env.measurements.stages(sessionIds: eligibleSessions.map(\.id))
        let nights = nights(from: eligibleSessions, stages: stages, history: history)
        let workouts = try !hidden.contains(MetricID.exerciseMinutes) && !hiddenTopics.contains(.movement)
            ? env.measurements.sessions(kind: .workout, from: history.readStart, to: history.today).filter {
                isUsable($0.provenance, sampleMode: sampleMode, hiddenSources: hiddenSources)
                    && history.isLocal($0.tzId)
            }
            : []
        var inputs: [String: [IntervalRecord]] = [:]
        let visibleMetrics: [(String, KnowledgeTopic)] = [
            (MetricID.steps, .movement), (MetricID.restingHeartRate, .heart),
            (MetricID.respiratoryRate, .breathing), (MetricID.hrv, .heart),
            (MetricID.floors, .movement), (MetricID.distance, .movement), (MetricID.exerciseMinutes, .movement)
        ]
        for (metric, topic) in visibleMetrics where !hidden.contains(metric) && !hiddenTopics.contains(topic) {
            inputs[metric] = try env.measurements.intervalRecords(metricId: metric, from: history.readStart,
                                                                   to: history.today).filter { row in
                isUsable(row.provenance, sampleMode: sampleMode, hiddenSources: hiddenSources)
                    && history.isLocal(row.tzId) && row.coverage >= 0.75 && row.value.isFinite
            }
        }
        let symptoms = includeFatigue
            ? (try? env.logging.symptoms(from: history.readStart, to: history.today)) ?? [] : []
        let sleepEndByDay = Dictionary(uniqueKeysWithValues: nights.compactMap { night in
            night.sessions.last.map { (night.day, $0.endAt) }
        })
        return build(history: history, nights: nights, intervals: inputs, sourceNames: names,
                     awakeVisible: !hidden.contains(MetricID.sleepAwake), tailored: tailored,
                     fatigue: fatiguePoints(symptoms, history: history, sampleMode: sampleMode, sleepEndByDay: sleepEndByDay),
                     hiddenTopics: hiddenTopics, workouts: workouts)
    }

    // At most three completed week windows are considered, newest first. Each is compared with
    // its own prior 28 complete days. A past change that met the gate is useful even if last week
    // was uneventful, and the card's evidence shows the actual dates for both groups.
    struct History {
        let timeZone: String
        let today: Date
        let readStart: Date
        let windows: [Window]
        private let weekendLocale: Locale

        init(now: Date, timeZone: String, weekendLocale: Locale = .current) {
            self.timeZone = timeZone
            self.weekendLocale = weekendLocale
            let today = DayAttribution.startOfDay(now, tz: timeZone)
            self.today = today
            var windows: [Window] = []
            for weeksAgo in 0..<3 {
                let end = DayAttribution.addingDays(-7 * weeksAgo, to: today, tz: timeZone)
                windows.append(Window(recentStart: DayAttribution.addingDays(-7, to: end, tz: timeZone),
                                      end: end,
                                      baselineStart: DayAttribution.addingDays(-35, to: end, tz: timeZone)))
            }
            self.windows = windows
            // Include the preceding evening of the earliest eligible sleep night.
            self.readStart = DayAttribution.addingDays(-50, to: today, tz: timeZone)
        }

        var calendar: Calendar { DayAttribution.calendar(tz: timeZone) }

        func isLocal(_ zone: String) -> Bool {
            guard let recorded = TimeZone(identifier: zone) else { return false }
            return recorded == TimeZone(identifier: timeZone)
        }

        func contains(_ date: Date) -> Bool { date >= readStart && date < today }

        func day(_ date: Date) -> Date { calendar.startOfDay(for: date) }

        func isWeekend(_ date: Date) -> Bool {
            var regional = calendar
            regional.locale = weekendLocale
            return regional.isDateInWeekend(date)
        }

        /// A civil time relative to the waking day's midnight. Unlike elapsed seconds, a day
        /// with a daylight-saving change preserves 07:00 as 420 minutes.
        func clockMinutes(_ date: Date, relativeTo day: Date) -> Double? {
            guard let offset = calendar.dateComponents([.day], from: self.day(date), to: day).day,
                  (0...1).contains(offset) else { return nil }
            let clock = calendar.dateComponents([.hour, .minute, .second], from: date)
            let hours = clock.hour ?? 0
            let minutes = clock.minute ?? 0
            let seconds = clock.second ?? 0
            let minuteOfDay = hours * 60 + minutes
            let relativeMinute = minuteOfDay - offset * 1_440
            return Double(relativeMinute) + Double(seconds) / 60
        }
    }

    struct Window {
        let recentStart: Date
        let end: Date
        let baselineStart: Date
    }

    struct RecordingSource: Hashable {
        let id: String
        let device: String?
        let path: IngestionPath
        let sample: Bool

        init(_ provenance: Provenance) {
            id = provenance.sourceId
            device = provenance.deviceId
            path = provenance.ingestionPath
            sample = provenance.qualityFlags.contains(.sampleData)
        }

        var sortKey: String { "\(id)|\(device ?? "")|\(path.rawValue)|\(sample)" }

        func label(names: [String: String]) -> LocalizedString {
            if sample { return .init(en: "Badan sample data", ar: "بيانات بدن التجريبية") }
            if let name = names[id] { return .init(en: name, ar: name) }
            return path.displayLabel
        }
    }

    private static func isUsable(_ provenance: Provenance, sampleMode: Bool, hiddenSources: Set<String>) -> Bool {
        let excluded: Set<QualityFlag> = [.artifactSuspected, .gapFilled, .lowCoverage]
        return !provenance.isSuppressed && !hiddenSources.contains(provenance.sourceId)
            && provenance.qualityFlags.contains(.sampleData) == sampleMode
            && excluded.isDisjoint(with: provenance.qualityFlags)
    }

    struct Night {
        let day: Date
        let source: RecordingSource
        let minutes: Double
        let onset: Double?
        let waking: Double?
        let awake: Double?
        let sessions: [Session]
    }

    static func nights(from sessions: [Session], stages: [String: [SessionStage]], history: History) -> [Night] {
        let byNight = Dictionary(grouping: sessions) { history.day($0.endAt) }
        return byNight.compactMap { day, group in
            let sorted = group.sorted { $0.startAt < $1.startAt }
            guard let first = sorted.first, let last = sorted.last,
                  sorted.allSatisfy({ RecordingSource($0.provenance) == RecordingSource(first.provenance) }),
                  zip(sorted, sorted.dropFirst()).allSatisfy({ $0.endAt <= $1.startAt }),
                  last.endAt.timeIntervalSince(first.startAt) <= 18 * 3600 else { return nil }
            let lengths = sorted.compactMap { session -> Double? in
                guard let seconds = session.detail.timeAsleepSeconds,
                      seconds.isFinite, seconds > 0, seconds <= session.durationSeconds + 1 else { return nil }
                return seconds / 60
            }
            guard lengths.count == sorted.count else { return nil }

            let firstStage = asleepStages(stages[first.id] ?? []).first
            let lastStage = asleepStages(stages[last.id] ?? []).last
            // Timing is taken from explicit asleep stages. A session can also contain time in
            // bed before sleep onset, so its outer bounds are not a substitute for those stages.
            let onset = firstStage.flatMap { history.clockMinutes($0.startAt, relativeTo: day) }
            let waking = lastStage.flatMap { history.clockMinutes($0.endAt, relativeTo: day) }
            let awake = sorted.count == 1 ? coveredAwakeMinutes(stages[first.id] ?? []) : nil
            return Night(day: day, source: RecordingSource(first.provenance), minutes: lengths.reduce(0, +),
                         onset: onset, waking: waking, awake: awake, sessions: sorted)
        }.sorted { $0.day < $1.day }
    }

    private static func asleepStages(_ stages: [SessionStage]) -> [SessionStage] {
        stages.filter { $0.stage != .awake && $0.stage != .inBed && $0.endAt > $0.startAt }
            .sorted { $0.startAt < $1.startAt }
    }

    /// An unobserved gap never becomes zero minutes awake. Count only explicit, non-overlapping
    /// awake stages between the first and last sleep stages of a sufficiently covered night.
    static func coveredAwakeMinutes(_ stages: [SessionStage]) -> Double? {
        let asleep = asleepStages(stages)
        guard let first = asleep.first, let last = asleep.last, last.endAt > first.startAt else { return nil }
        let staged = stages
            .filter { $0.stage != .inBed && $0.endAt > first.startAt && $0.startAt < last.endAt }
            .sorted { $0.startAt < $1.startAt }
        guard zip(staged, staged.dropFirst()).allSatisfy({ $0.endAt <= $1.startAt }) else { return nil }
        var covered: TimeInterval = 0
        var awake: TimeInterval = 0
        for stage in staged {
            let seconds = min(stage.endAt, last.endAt).timeIntervalSince(max(stage.startAt, first.startAt))
            guard seconds > 0 else { return nil }
            covered += seconds
            if stage.stage == .awake { awake += seconds }
        }
        guard covered >= 0.9 * last.endAt.timeIntervalSince(first.startAt) else { return nil }
        return awake / 60
    }

    struct DailyReading {
        let point: KnowledgePoint
        let source: RecordingSource
    }

    private static func intervalReadings(_ rows: [IntervalRecord], history: History,
                                         fullDay: Bool) -> [DailyReading] {
        let eligible = rows.filter { row in
            guard history.contains(row.startAt) else { return false }
            guard fullDay else { return row.aggregation == .mean && row.value > 0 }
            let day = history.day(row.startAt)
            let next = DayAttribution.addingDays(1, to: day, tz: history.timeZone)
            // A positive recorded total does not guarantee watch wear throughout the day. An
            // explicit zero may also be the result of deleted HealthKit samples, so omit it.
            return row.aggregation == .sum && row.value > 0
                && row.startAt == day && abs(row.endAt.timeIntervalSince(next)) < 1
        }
        return Dictionary(grouping: eligible, by: { RecordingSource($0.provenance) }).flatMap { source, records in
            Dictionary(grouping: records, by: { history.day($0.startAt) }).compactMap { day, rows in
                // When a source recomputes a canonical value, take its newest replacement. Tied
                // replacements with different values are ambiguous and cannot become a reading.
                guard let latest = rows.map(\.updatedAt).max() else { return nil }
                let values = Set(rows.filter { $0.updatedAt == latest }.map(\.value))
                guard values.count == 1, let value = values.first else { return nil }
                return DailyReading(point: KnowledgePoint(date: day, value: value), source: source)
            }
        }
    }

    private static func overnightReadings(_ rows: [IntervalRecord], nights: [Night],
                                          middleOfSession: Bool = false) -> [DailyReading] {
        // Include only observations wholly inside the same device's recorded sleep session.
        // For HRV, take the middle half to limit changes in time of sampling. Group within the
        // night so a heavily sampled night contributes the same as a quiet one.
        nights.compactMap { night in
            let matching = rows.filter { row in
                row.value > 0 && row.aggregation == .mean && row.endAt >= row.startAt
                    && RecordingSource(row.provenance) == night.source
                    && night.sessions.contains { session in
                        let margin = middleOfSession ? session.durationSeconds / 4 : 0
                        let start = session.startAt.addingTimeInterval(margin)
                        let end = session.endAt.addingTimeInterval(-margin)
                        return row.startAt >= start && row.startAt < end && row.endAt <= end
                    }
            }
            let readings = Dictionary(grouping: matching, by: \.startAt).compactMap { _, rows -> Double? in
                let values = Set(rows.map(\.value))
                return values.count == 1 ? values.first : nil
            }
            guard !readings.isEmpty else { return nil }
            return DailyReading(point: .init(date: night.day, value: CorrelationMath.median(readings)), source: night.source)
        }
    }

    static let minutes = LocalizedString(en: "min", ar: "دقيقة")
    static let bpm = LocalizedString(en: "bpm", ar: "نبضة/دقيقة")
    private static let recent = LocalizedString(en: "7-day window", ar: "نافذة من ٧ أيام")
    private static let past = LocalizedString(en: "Previous 28 days", ar: "الأيام الـ٢٨ السابقة")

    struct Rule {
        let id: String
        let rank: Int
        let topic: KnowledgeTopic
        let title: LocalizedString
        let unit: LocalizedString
        let minimumDifference: Double
        var minimumRelativeDifference: Double = 0
        var fractionalDigits: Int = 0
        var compareSpread = false
        var clockShift = false
        var dependentTopics: Set<KnowledgeTopic> = []
        let context: LocalizedString
        let increase: LocalizedString
        let decrease: LocalizedString
    }

    static func build(history: History, nights: [Night], intervals: [String: [IntervalRecord]],
                      sourceNames: [String: String], awakeVisible: Bool = true, tailored: [KnowledgeCard] = [],
                      fatigue: [KnowledgePoint] = [], hiddenTopics: Set<KnowledgeTopic> = [],
                      workouts: [Session] = []) -> [KnowledgeCard] {
        var cards: [KnowledgeCard] = []
        let sleepLength = nights.map { DailyReading(point: .init(date: $0.day, value: $0.minutes), source: $0.source) }
        let sleepStart = nights.compactMap { night in
            night.onset.map { DailyReading(point: .init(date: night.day, value: $0), source: night.source) }
        }
        let sleepEnd = nights.compactMap { night in
            night.waking.map { DailyReading(point: .init(date: night.day, value: $0), source: night.source) }
        }
        let awake = nights.compactMap { night in
            night.awake.map { DailyReading(point: .init(date: night.day, value: $0), source: night.source) }
        }
        let pulse = intervalReadings(intervals[MetricID.restingHeartRate] ?? [], history: history, fullDay: false)
        let steps = intervalReadings(intervals[MetricID.steps] ?? [], history: history, fullDay: true)
        let floors = intervalReadings(intervals[MetricID.floors] ?? [], history: history, fullDay: true)
        let distance = intervalReadings(intervals[MetricID.distance] ?? [], history: history, fullDay: true)
            .map { DailyReading(point: .init(date: $0.point.date, value: $0.point.value / 1_000), source: $0.source) }
        let exercise = intervalReadings(intervals[MetricID.exerciseMinutes] ?? [], history: history, fullDay: true)
        let workoutDays = workoutTotals(workouts, history: history)
        let breathing = overnightReadings(intervals[MetricID.respiratoryRate] ?? [], nights: nights)
        let hrv = overnightReadings(intervals[MetricID.hrv] ?? [], nights: nights, middleOfSession: true)

        var describedSleepTiming = false
        if var sleep = trend(sleepRule, readings: sleepLength, windows: history.windows, names: sourceNames, timeZoneID: history.timeZone) {
            if let evidence = sleep.evidence,
               let note = timingNote(evidence: evidence, nights: nights) {
                describedSleepTiming = true
                sleep = KnowledgeCard(id: sleep.id, topic: sleep.topic, rank: sleep.rank, title: sleep.title,
                    summary: .init(en: sleep.summary.en + " " + note.en, ar: sleep.summary.ar + " " + note.ar),
                    evidence: evidence)
            }
            cards.append(sleep)
        }
        for (rule, readings) in [(restingPulseRule, pulse), (breathingRule, breathing), (walkRule, steps),
                                 (awakeRule, awakeVisible ? awake : []), (sleepConsistencyRule, sleepStart),
                                 (floorsRule, floors), (hrvRule, hrv), (distanceRule, distance),
                                 (wakeConsistencyRule, sleepEnd)] {
            if let card = trend(rule, readings: readings, windows: history.windows, names: sourceNames, timeZoneID: history.timeZone) {
                cards.append(card)
            }
        }
        // A sleep-duration card may already explain a clock shift. Show the separate clock card
        // only when the duration comparison did not tell that part of the story.
        if !describedSleepTiming {
            let onset = trend(sleepStartRule, readings: sleepStart, windows: history.windows, names: sourceNames, timeZoneID: history.timeZone)
            let waking = trend(sleepEndRule, readings: sleepEnd, windows: history.windows, names: sourceNames, timeZoneID: history.timeZone)
            if let clockFinding = preferredClockShift(onset, waking) { cards.append(clockFinding) }
        }

        if let card = trend(exerciseRule, readings: exercise, windows: history.windows, names: sourceNames, timeZoneID: history.timeZone)
            ?? trend(workoutRule, readings: workoutDays.map(\.reading), windows: history.windows, names: sourceNames, timeZoneID: history.timeZone) {
            cards.append(card)
        }

        for (rule, readings) in [(weekendSleepRule, sleepLength), (weekendWakeRule, sleepEnd),
                                 (weekendStepsRule, steps), (weekendPulseRule, pulse)] {
            if let card = weekend(rule, readings: readings, history: history, names: sourceNames) {
                cards.append(card)
            }
        }

        let earlierSteps = nextDay(steps, history: history)
        let earlierWorkouts = nextDay(workoutDays.map(\.reading), history: history)
        let earlierWorkoutsBeforeSleep = priorWorkouts(workoutDays, before: nights, history: history)
        let cross: [(ExposureRule, [DailyReading], [DailyReading])] = [
            (sleepPulseRule, sleepLength, pulse),
            (movementPulseRule, earlierSteps, pulse),
            (stepsSleepRule, earlierSteps, sleepLength),
            (sleepStepsRule, sleepLength, steps),
            (workoutSleepRule, earlierWorkoutsBeforeSleep, sleepLength),
            (workoutPulseRule, earlierWorkouts, pulse),
            (fragmentedSleepPulseRule, awakeVisible ? awake : [], pulse),
            (shortSleepBreathingRule, sleepLength, breathing)
        ]
        for (rule, exposure, outcome) in cross {
            let required = rule.dependentTopics.union([rule.topic])
            guard required.isDisjoint(with: hiddenTopics) else { continue }
            if let card = matchedOutcome(rule, exposure: exposure, outcome: outcome,
                                         history: history, names: sourceNames) {
                cards.append(card)
            }
        }
        var series: [KnowledgeBodyInterpretation.Signal: [KnowledgeBodyInterpretation.Series]] = [:]
        for (signal, readings) in [(KnowledgeBodyInterpretation.Signal.sleep, sleepLength), (.pulse, pulse),
                                   (.breathing, breathing), (.steps, steps)] {
            let sources = Dictionary(grouping: readings, by: \.source)
            series[signal] = sources.sorted { $0.key.sortKey < $1.key.sortKey }.map { entry in
                .init(source: entry.key.label(names: sourceNames), points: entry.value.map(\.point))
            }
        }
        if !fatigue.isEmpty {
            series[.fatigue] = [.init(source: .init(en: "Fatigue diary", ar: "سجل التعب"), points: fatigue)]
        }
        return KnowledgeBodyInterpretation.apply(to: cards.sorted { $0.rank < $1.rank } + tailored,
                                                  series: series, timeZoneID: history.timeZone,
                                                  hiddenTopics: hiddenTopics)
    }

    static func fatiguePoints(_ entries: [SymptomEntry], history: History, sampleMode: Bool,
                              sleepEndByDay: [Date: Date]) -> [KnowledgePoint] {
        let daytime = entries.filter { entry in
            entry.symptomId == "fatigue" && (0...10).contains(entry.severity)
                && entry.id.hasPrefix("demo-") == sampleMode && history.isLocal(entry.tzId)
                && history.contains(entry.occurredAt)
                && (10..<18).contains(history.calendar.component(.hour, from: entry.occurredAt))
        }
        return Dictionary(grouping: daytime, by: { history.day($0.occurredAt) }).compactMap { day, group in
            // Keep one daytime report per day. Multiple entries may be prompted by an unusually
            // difficult day and cannot be treated as additional independent observations.
            guard group.count == 1, let report = group.first, let sleepEnd = sleepEndByDay[day],
                  report.occurredAt >= sleepEnd else { return nil }
            return KnowledgePoint(date: day, value: Double(report.severity))
        }.sorted { $0.date < $1.date }
    }

    private struct WorkoutDay {
        let reading: DailyReading
        let lastEnd: Date
    }

    private static func workoutTotals(_ sessions: [Session], history: History) -> [WorkoutDay] {
        let usable = sessions.filter { $0.kind == .workout && history.contains($0.startAt)
            && $0.endAt > $0.startAt
            && $0.endAt <= DayAttribution.addingDays(1, to: history.day($0.startAt), tz: history.timeZone) }
        let bySource = Dictionary(grouping: usable) { RecordingSource($0.provenance) }
        return bySource.flatMap { source, sessions in
            Dictionary(grouping: sessions) { history.day($0.startAt) }.compactMap { date, sessions in
                let sorted = sessions.sorted { $0.startAt < $1.startAt }
                guard let last = sorted.last,
                      zip(sorted, sorted.dropFirst()).allSatisfy({ $0.endAt <= $1.startAt }) else { return nil }
                let value = sorted.reduce(0.0) { $0 + $1.durationSeconds } / 60
                return WorkoutDay(reading: .init(point: .init(date: date, value: value), source: source),
                                  lastEnd: last.endAt)
            }
        }
    }

    private static func nextDay(_ readings: [DailyReading], history: History) -> [DailyReading] {
        readings.map { reading in
            let day = DayAttribution.addingDays(1, to: reading.point.date, tz: history.timeZone)
            return DailyReading(point: .init(date: day, value: reading.point.value), source: reading.source)
        }
    }

    private static func priorWorkouts(_ workoutDays: [WorkoutDay], before nights: [Night],
                                      history: History) -> [DailyReading] {
        let starts = Dictionary(uniqueKeysWithValues: nights.compactMap { night in
            night.sessions.first.map { (night.day, $0.startAt) }
        })
        return workoutDays.compactMap { workout in
            let day = DayAttribution.addingDays(1, to: workout.reading.point.date, tz: history.timeZone)
            guard let sleepStart = starts[day], workout.lastEnd <= sleepStart else { return nil }
            return DailyReading(point: .init(date: day, value: workout.reading.point.value), source: workout.reading.source)
        }
    }

    private static func preferredClockShift(_ onset: KnowledgeCard?, _ waking: KnowledgeCard?) -> KnowledgeCard? {
        guard let onset, let first = onset.evidence else { return waking }
        guard let waking, let last = waking.evidence else { return onset }
        let onsetDate = first.current.points.last?.date ?? .distantPast
        let wakeDate = last.current.points.last?.date ?? .distantPast
        if onsetDate != wakeDate { return onsetDate > wakeDate ? onset : waking }
        return abs(first.current.median ?? 0) >= abs(last.current.median ?? 0) ? onset : waking
    }

    private static func weekend(_ rule: Rule, readings: [DailyReading], history: History,
                                names: [String: String]) -> KnowledgeCard? {
        let start = DayAttribution.addingDays(-42, to: history.today, tz: history.timeZone)
        let valid = readings.filter { $0.point.date >= start && $0.point.date < history.today }
        let sources = Dictionary(grouping: valid, by: \.source).sorted { first, second in
            first.value.count == second.value.count ? first.key.sortKey < second.key.sortKey
                : first.value.count > second.value.count
        }
        let calendar = history.calendar
        for (source, rows) in sources {
            let byWeek = Dictionary(grouping: rows.map(\.point)) {
                calendar.dateInterval(of: .weekOfYear, for: $0.date)?.start ?? .distantPast
            }
            let completeWeeks = byWeek.values.filter { week in
                week.contains { history.isWeekend($0.date) } && week.contains { !history.isWeekend($0.date) }
            }
            guard completeWeeks.count >= 4 else { continue }
            let comparable = completeWeeks.flatMap { $0 }
            var weekends = KnowledgeGroup(label: .init(en: "Weekend", ar: "عطلة نهاية الأسبوع"),
                                          points: comparable.filter { history.isWeekend($0.date) })
            var otherDays = KnowledgeGroup(label: .init(en: "Other days", ar: "الأيام الأخرى"),
                                           points: comparable.filter { !history.isWeekend($0.date) })
            guard weekends.points.count >= 6, otherDays.points.count >= 12 else { continue }
            if rule.clockShift, let center = otherDays.median {
                weekends = relativeClockTimes(weekends, baseline: center)
                otherDays = relativeClockTimes(otherDays, baseline: center)
            }
            guard let evidence = KnowledgeComparison.evidence(
                current: weekends, comparison: otherDays, unit: rule.unit,
                source: source.label(names: names), context: rule.context,
                minimumPerGroup: 6, strongPerGroup: 9, timeZoneID: history.timeZone
            ), let current = evidence.current.median, let comparison = evidence.comparison.median else { continue }
            let delta = current - comparison
            guard abs(delta) >= max(rule.minimumDifference, abs(comparison) * rule.minimumRelativeDifference) else {
                continue
            }
            return KnowledgeCard(id: rule.id, topic: rule.topic, rank: rule.rank, title: rule.title,
                                 summary: inserting(delta: abs(delta), digits: rule.fractionalDigits,
                                                    into: delta > 0 ? rule.increase : rule.decrease),
                                 evidence: evidence)
        }
        return nil
    }

    private static func relativeClockTimes(_ group: KnowledgeGroup, baseline: Double) -> KnowledgeGroup {
        KnowledgeGroup(label: group.label, points: group.points.map { point in
            KnowledgePoint(date: point.date, value: point.value - baseline)
        })
    }

    private static func trend(_ rule: Rule, readings: [DailyReading], windows: [Window],
                              names: [String: String], timeZoneID: String? = nil) -> KnowledgeCard? {
        let bySource = Dictionary(grouping: readings, by: \.source)
        let sources = bySource.keys.sorted {
            let lhs = bySource[$0]?.count ?? 0
            let rhs = bySource[$1]?.count ?? 0
            return lhs == rhs ? $0.sortKey < $1.sortKey : lhs > rhs
        }
        for window in windows {
            for source in sources {
                let points = (bySource[source] ?? []).map(\.point)
                var current = KnowledgeGroup(label: recent, points: points.filter { $0.date >= window.recentStart && $0.date < window.end })
                var comparison = KnowledgeGroup(label: past, points: points.filter { $0.date >= window.baselineStart && $0.date < window.recentStart })
                if rule.compareSpread {
                    current = deviations(current)
                    comparison = deviations(comparison)
                }
                if rule.clockShift, let center = comparison.median {
                    current = relativeClockTimes(current, baseline: center)
                    comparison = relativeClockTimes(comparison, baseline: center)
                }
                guard comparison.points.count >= 18,
                      let evidence = KnowledgeComparison.evidence(current: current, comparison: comparison,
                          unit: rule.unit, source: source.label(names: names), context: rule.context,
                          minimumPerGroup: 5, strongPerGroup: 7, timeZoneID: timeZoneID),
                      let currentValue = evidence.current.median, let previousValue = evidence.comparison.median else { continue }
                let delta = currentValue - previousValue
                let substantial = max(rule.minimumDifference, abs(previousValue) * rule.minimumRelativeDifference)
                guard abs(delta) >= substantial else { continue }
                let summary = (delta > 0 ? rule.increase : rule.decrease)
                return KnowledgeCard(id: rule.id, topic: rule.topic, rank: rule.rank, title: rule.title,
                                     summary: inserting(delta: abs(delta), digits: rule.fractionalDigits, into: summary),
                                     evidence: evidence, dependentTopics: rule.dependentTopics)
            }
        }
        return nil
    }

    private static func deviations(_ group: KnowledgeGroup) -> KnowledgeGroup {
        guard let center = group.median else { return group }
        return KnowledgeGroup(label: group.label, points: group.points.map { point in
            KnowledgePoint(date: point.date, value: abs(point.value - center))
        })
    }

    private static func timingNote(evidence: KnowledgeEvidence, nights: [Night]) -> LocalizedString? {
        let current = Set(evidence.current.points.map(\.date))
        let past = Set(evidence.comparison.points.map(\.date))
        func endpoints(_ days: Set<Date>) -> (onset: Double, waking: Double)? {
            let pairs = nights.filter { days.contains($0.day) }.compactMap { night -> (Double, Double)? in
                guard let onset = night.onset, let waking = night.waking else { return nil }
                return (onset, waking)
            }
            guard pairs.count >= max(5, (4 * days.count + 4) / 5) else { return nil }
            return (CorrelationMath.median(pairs.map { $0.0 }), CorrelationMath.median(pairs.map { $0.1 }))
        }
        guard let recent = endpoints(current), let prior = endpoints(past),
              let currentDuration = evidence.current.median, let priorDuration = evidence.comparison.median else { return nil }
        let onset = recent.onset - prior.onset
        let waking = recent.waking - prior.waking
        let amount = max(abs(onset), abs(waking))
        let durationGain = currentDuration > priorDuration
        let favorsDuration = abs(onset) >= abs(waking) ? (onset < 0) == durationGain : (waking > 0) == durationGain
        guard amount >= 15, favorsDuration, abs(abs(onset) - abs(waking)) >= 10 else { return nil }
        let sentence: LocalizedString
        if abs(onset) >= abs(waking) {
            sentence = onset > 0
                ? .init(en: "Recorded sleep began {n} min later.", ar: "بدأ نومك المسجّل متأخرًا بـ{n} دقيقة.")
                : .init(en: "Recorded sleep began {n} min earlier.", ar: "بدأ نومك المسجّل أبكر بـ{n} دقيقة.")
        } else {
            sentence = waking > 0
                ? .init(en: "Recorded sleep ended {n} min later.", ar: "انتهى نومك المسجّل متأخرًا بـ{n} دقيقة.")
                : .init(en: "Recorded sleep ended {n} min earlier.", ar: "انتهى نومك المسجّل أبكر بـ{n} دقيقة.")
        }
        return inserting(delta: amount, digits: 0, into: sentence)
    }

    struct ExposureRule {
        let id: String
        let rank: Int
        let title: LocalizedString
        let labels: (lower: LocalizedString, higher: LocalizedString)
        let difference: Double
        var topic: KnowledgeTopic = .heart
        var dependentTopics: Set<KnowledgeTopic> = []
        var unit: LocalizedString = bpm
        var outcomeDifference: Double = 2
        var fractionalDigits: Int = 0
        let context: LocalizedString
        let increase: LocalizedString
        let decrease: LocalizedString
    }

    private struct SourcePair: Hashable {
        let exposure: RecordingSource
        let outcome: RecordingSource

        var sortKey: String { "\(exposure.sortKey)|\(outcome.sortKey)" }

        func label(names: [String: String]) -> LocalizedString {
            let first = outcome.label(names: names)
            let second = exposure.label(names: names)
            return first.en == second.en ? first : .init(en: "\(first.en), \(second.en)", ar: "\(first.ar)، \(second.ar)")
        }
    }

    private static func matchedOutcome(_ rule: ExposureRule, exposure: [DailyReading], outcome: [DailyReading],
                                     history: History, names: [String: String]) -> KnowledgeCard? {
        struct Observation {
            let exposure: DailyReading
            let outcome: DailyReading
        }
        // One independent outcome per recorded day. Both source/device identities remain
        // fixed across groups. Match nearby instances of the same weekday without replacement.
        let outcomes = Dictionary(grouping: outcome, by: { $0.point.date })
        let cohorts = Dictionary(grouping: exposure.flatMap { exposure in
            (outcomes[exposure.point.date] ?? []).map { Observation(exposure: exposure, outcome: $0) }
        }, by: { SourcePair(exposure: $0.exposure.source, outcome: $0.outcome.source) })
        let ranked = cohorts.keys.sorted {
            let first = cohorts[$0]?.count ?? 0
            let second = cohorts[$1]?.count ?? 0
            return first == second ? $0.sortKey < $1.sortKey : first > second
        }
        let calendar = history.calendar
        for sources in ranked {
            guard let records = cohorts[sources], records.count >= 16 else { continue }
            let sorted = records.sorted {
                let a = $0.exposure.point
                let b = $1.exposure.point
                return a.value == b.value ? a.date < b.date : a.value < b.value
            }
            let count = sorted.count / 3
            var candidates = Array(sorted.suffix(count))
            var lower: [KnowledgePoint] = []
            var higher: [KnowledgePoint] = []
            for observation in sorted.prefix(count) {
                let reference = observation.exposure.point
                let weekday = calendar.component(.weekday, from: reference.date)
                let eligible = candidates.indices.filter { index in
                    let candidate = candidates[index].exposure.point
                    let gap = abs(calendar.dateComponents([.day], from: reference.date, to: candidate.date).day ?? 99)
                    return calendar.component(.weekday, from: candidate.date) == weekday
                        && candidate.value - reference.value >= rule.difference && gap <= 21
                }
                guard let match = eligible.min(by: {
                    let lhs = candidates[$0].exposure.point.date
                    let rhs = candidates[$1].exposure.point.date
                    let ld = abs(lhs.timeIntervalSince(reference.date))
                    let rd = abs(rhs.timeIntervalSince(reference.date))
                    return ld == rd ? lhs < rhs : ld < rd
                }) else { continue }
                lower.append(observation.outcome.point)
                higher.append(candidates.remove(at: match).outcome.point)
            }
            let differences = zip(lower, higher).map { $0.value - $1.value }
            let pairedDelta = CorrelationMath.median(differences)
            guard abs(pairedDelta) >= rule.outcomeDifference,
                  differences.filter({ pairedDelta > 0 ? $0 > 0 : $0 < 0 }).count * 3 >= differences.count * 2,
                  let evidence = KnowledgeComparison.evidence(
                    current: .init(label: rule.labels.lower, points: lower),
                    comparison: .init(label: rule.labels.higher, points: higher),
                    unit: rule.unit, source: sources.label(names: names), context: rule.context,
                    minimumPerGroup: 5, strongPerGroup: 8, timeZoneID: history.timeZone),
                  let lowerExposure = evidence.current.median, let higherExposure = evidence.comparison.median,
                  abs(lowerExposure - higherExposure) >= rule.outcomeDifference,
                  (lowerExposure > higherExposure) == (pairedDelta > 0) else { continue }
            let delta = lowerExposure - higherExposure
            return KnowledgeCard(id: rule.id, topic: rule.topic, rank: rule.rank, title: rule.title,
                summary: inserting(delta: abs(delta), digits: rule.fractionalDigits, into: delta > 0 ? rule.increase : rule.decrease),
                evidence: evidence, dependentTopics: rule.dependentTopics)
        }
        return nil
    }

    static func inserting(delta: Double, digits: Int, into template: LocalizedString) -> LocalizedString {
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(digits))
        return .init(en: template.en.replacingOccurrences(of: "{n}", with: delta.formatted(style.locale(AppLanguage.en.locale))),
                     ar: template.ar.replacingOccurrences(of: "{n}", with: delta.formatted(style.locale(AppLanguage.ar.locale))))
    }

    private static let sleepPulseRule = ExposureRule(
        id: "general.pulse-after-short-sleep", rank: 24,
        title: .init(en: "Your pulse after shorter sleep", ar: "نبضك بعد نوم أقصر"),
        labels: (.init(en: "After shorter sleep", ar: "بعد نوم أقصر"),
                 .init(en: "After longer sleep", ar: "بعد نوم أطول")),
        difference: 30, dependentTopics: [.sleep],
        context: .init(en: "Badan paired nearby instances of the same weekday with at least 30 minutes of recorded sleep difference. Other factors can also affect pulse.",
                       ar: "قارن بدن أيامًا متقاربة من اليوم نفسه في الأسبوع بفارق ٣٠ دقيقة على الأقل في النوم المسجّل. قد تؤثر عوامل أخرى في النبض."),
        increase: .init(en: "Your resting pulse was typically {n} bpm higher after shorter nights in the matched days.",
                        ar: "كان نبض الراحة عادة أعلى بـ{n} نبضة/دقيقة بعد الليالي الأقصر في الأيام المقارنة."),
        decrease: .init(en: "Your resting pulse was typically {n} bpm lower after shorter nights in the matched days.",
                        ar: "كان نبض الراحة عادة أقل بـ{n} نبضة/دقيقة بعد الليالي الأقصر في الأيام المقارنة."))
    private static let movementPulseRule = ExposureRule(
        id: "general.steps-and-pulse", rank: 2,
        title: .init(en: "Your steps and next-day pulse", ar: "خطواتك ونبضك في اليوم التالي"),
        labels: (.init(en: "After fewer steps", ar: "بعد خطوات أقل"),
                 .init(en: "After more steps", ar: "بعد خطوات أكثر")),
        difference: 1500, dependentTopics: [.movement],
        context: .init(en: "Badan paired nearby instances of the same weekday. Recorded step counts on the day before each pulse reading differed by at least 1,500. Device wear and other routines can influence the pattern.",
                       ar: "قارن بدن أيامًا متقاربة من اليوم نفسه في الأسبوع. كان الفرق بين إجمالي الخطوات المسجّل في اليوم السابق لكل قراءة نبض ١٥٠٠ خطوة على الأقل. قد يؤثر ارتداء الجهاز والروتين اليومي في هذا النمط."),
        increase: .init(en: "Your next-day resting pulse was typically {n} bpm higher after days with fewer recorded steps.",
                        ar: "كان نبض الراحة في اليوم التالي عادة أعلى بـ{n} نبضة/دقيقة بعد أيام سجّلت فيها خطوات أقل."),
        decrease: .init(en: "Your next-day resting pulse was typically {n} bpm lower after days with fewer recorded steps.",
                        ar: "كان نبض الراحة في اليوم التالي عادة أقل بـ{n} نبضة/دقيقة بعد أيام سجّلت فيها خطوات أقل."))

    private static let sleepRule = Rule(
        id: "general.sleep-duration", rank: 1, topic: .sleep,
        title: .init(en: "How your sleep changed", ar: "كيف تغيّر نومك"),
        unit: minutes, minimumDifference: 25,
        context: .init(en: "Each point totals recorded primary sleep ending that day. Timing uses recorded sleep stages when enough were available.",
                       ar: "تمثل كل نقطة مجموع النوم الرئيسي المسجّل الذي انتهى في ذلك اليوم. يعتمد التوقيت على مراحل النوم عندما تتوفر بقدر كافٍ."),
        increase: .init(en: "Your median sleep was {n} min longer in this seven-day window than in the previous 28 days.",
                        ar: "كان وسيط مدة نومك أطول بـ{n} دقيقة في هذه الأيام السبعة مقارنةً بالأيام الـ٢٨ السابقة."),
        decrease: .init(en: "Your median sleep was {n} min shorter in this seven-day window than in the previous 28 days.",
                        ar: "كان وسيط مدة نومك أقصر بـ{n} دقيقة في هذه الأيام السبعة مقارنةً بالأيام الـ٢٨ السابقة."))
    private static let restingPulseRule = Rule(
        id: "general.resting-pulse", rank: 3, topic: .heart,
        title: .init(en: "Your resting pulse over time", ar: "نبضك في الراحة مع مرور الوقت"),
        unit: bpm, minimumDifference: 3,
        context: .init(en: "This compares daily resting pulse from the same source. Sleep changes, illness and activity can all affect the readings.",
                       ar: "تقارن البطاقة نبض الراحة اليومي من المصدر نفسه. قد تؤثر تغيّرات النوم والمرض والنشاط في القراءات."),
        increase: .init(en: "Your median resting pulse was {n} bpm higher in this seven-day window.",
                        ar: "كان وسيط نبض الراحة أعلى بـ{n} نبضة/دقيقة في هذه الأيام السبعة."),
        decrease: .init(en: "Your median resting pulse was {n} bpm lower in this seven-day window.",
                        ar: "كان وسيط نبض الراحة أقل بـ{n} نبضة/دقيقة في هذه الأيام السبعة."))
    private static let breathingRule = Rule(
        id: "general.breathing-during-sleep", rank: 6, topic: .breathing,
        title: .init(en: "Your breathing during sleep", ar: "تنفسك أثناء النوم"),
        unit: .init(en: "breaths/min", ar: "نفس/دقيقة"), minimumDifference: 0.6, fractionalDigits: 1,
        dependentTopics: [.sleep],
        context: .init(en: "Each night contributes the median of its recorded breathing readings during a sleep session. Nights without matching sleep and breathing records are absent.",
                       ar: "تمثل كل ليلة وسيط قراءات التنفس خلال فترة نوم مسجّلة. تُستبعد الليالي التي لا تتطابق فيها سجلات النوم والتنفس."),
        increase: .init(en: "You recorded {n} more breaths per minute during sleep in this seven-day window.",
                        ar: "سجّلت أثناء النوم زيادة قدرها {n} نفس/دقيقة في هذه الأيام السبعة."),
        decrease: .init(en: "You recorded {n} fewer breaths per minute during sleep in this seven-day window.",
                        ar: "سجّلت أثناء النوم انخفاضًا قدره {n} نفس/دقيقة في هذه الأيام السبعة."))
    private static let walkRule = Rule(
        id: "general.recorded-steps", rank: 16, topic: .movement,
        title: .init(en: "A shift in your daily steps", ar: "تغيّر في خطواتك اليومية"),
        unit: .init(en: "steps", ar: "خطوة"), minimumDifference: 600, minimumRelativeDifference: 0.08,
        context: .init(en: "The comparison uses recorded daily totals. Carrying your phone or wearing your watch differently can change those totals.",
                       ar: "تستخدم المقارنة إجمالي الخطوات المسجّلة لكل يوم. قد يتغير الإجمالي إذا تغيّرت طريقة حمل الهاتف أو ارتداء الساعة."),
        increase: .init(en: "You recorded {n} more steps on a typical day in this seven-day window.",
                        ar: "سجّلت {n} خطوة إضافية في اليوم المعتاد خلال هذه الأيام السبعة."),
        decrease: .init(en: "You recorded {n} fewer steps on a typical day in this seven-day window.",
                        ar: "سجّلت {n} خطوة أقل في اليوم المعتاد خلال هذه الأيام السبعة."))
    private static let awakeRule = Rule(
        id: "general.awake-during-sleep", rank: 19, topic: .sleep,
        title: .init(en: "Time awake during sleep", ar: "وقت الاستيقاظ أثناء النوم"),
        unit: minutes, minimumDifference: 10,
        context: .init(en: "This uses time marked awake between the first and last recorded sleep stages. It uses only nights with enough stage coverage.",
                       ar: "تحسب البطاقة وقت اليقظة بين أول مرحلة نوم مسجّلة وآخرها، وتستخدم فقط الليالي التي تتوفر فيها مراحل نوم كافية."),
        increase: .init(en: "Your device recorded {n} more minutes awake per typical night in this seven-day window.",
                        ar: "سجّل جهازك {n} دقيقة يقظة إضافية في الليلة المعتادة خلال هذه الأيام السبعة."),
        decrease: .init(en: "Your device recorded {n} fewer minutes awake per typical night in this seven-day window.",
                        ar: "سجّل جهازك {n} دقيقة يقظة أقل في الليلة المعتادة خلال هذه الأيام السبعة."))
    private static let sleepConsistencyRule = Rule(
        id: "general.sleep-start-consistency", rank: 20, topic: .sleep,
        title: .init(en: "How steady your sleep start was", ar: "مدى انتظام بداية نومك"),
        unit: minutes, minimumDifference: 12, compareSpread: true,
        context: .init(en: "Each dot shows how far that night's first recorded sleep was from the typical start time for its own period.",
                       ar: "توضح كل نقطة الفارق بين بداية النوم المسجّلة في تلك الليلة وموعد البداية المعتاد في فترتها."),
        increase: .init(en: "Sleep started {n} min farther from its usual time in this seven-day window.",
                        ar: "ابتعدت بداية نومك عن وقتها المعتاد بـ{n} دقيقة إضافية في هذه الأيام السبعة."),
        decrease: .init(en: "Sleep started {n} min closer to its usual time in this seven-day window.",
                        ar: "اقتربت بداية نومك من وقتها المعتاد بـ{n} دقيقة إضافية في هذه الأيام السبعة."))

    private static let floorsRule = Rule(
        id: "general.flights-climbed", rank: 34, topic: .movement,
        title: .init(en: "A change in stairs climbed", ar: "تغيّر في صعود الدرج"),
        unit: .init(en: "flights", ar: "مجموعات درج"), minimumDifference: 2, minimumRelativeDifference: 0.2,
        context: .init(en: "This compares days with recorded climbs. Where you carry your device can affect the total.",
                       ar: "تقارن البطاقة الأيام التي سُجّل فيها صعود الدرج. قد يؤثر موضع حمل الجهاز في الإجمالي."),
        increase: .init(en: "On days with recorded climbs, you climbed {n} more flights on a typical day in this window.",
                        ar: "في الأيام التي سُجّل فيها صعود الدرج، زاد المعتاد لك بمقدار {n} خلال هذه الفترة."),
        decrease: .init(en: "On days with recorded climbs, you climbed {n} fewer flights on a typical day in this window.",
                        ar: "في الأيام التي سُجّل فيها صعود الدرج، قلّ المعتاد لك بمقدار {n} خلال هذه الفترة."))
    private static let hrvRule = Rule(
        id: "general.hrv-during-sleep", rank: 86, topic: .heart,
        title: .init(en: "Variation between heartbeats during sleep", ar: "تباين الفواصل بين ضربات القلب أثناء النوم"),
        unit: .init(en: "ms", ar: "مللي ثانية"), minimumDifference: 8, minimumRelativeDifference: 0.15,
        dependentTopics: [.sleep],
        context: .init(en: "This uses only heart rate variability readings from the same source during the middle half of recorded sleep. Measurements can vary with timing and device.",
                       ar: "تستخدم البطاقة قراءات تباين نبض القلب من المصدر نفسه خلال النصف الأوسط من النوم المسجّل. قد تختلف القياسات باختلاف التوقيت والجهاز."),
        increase: .init(en: "Your typical sleeping heart rate variability was {n} ms higher in this seven-day window.",
                        ar: "كان تباين نبض القلب المعتاد أثناء النوم أعلى بـ{n} مللي ثانية في هذه الأيام السبعة."),
        decrease: .init(en: "Your typical sleeping heart rate variability was {n} ms lower in this seven-day window.",
                        ar: "كان تباين نبض القلب المعتاد أثناء النوم أقل بـ{n} مللي ثانية في هذه الأيام السبعة."))

}
