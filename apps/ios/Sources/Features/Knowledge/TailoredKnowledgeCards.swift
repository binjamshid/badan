import Foundation

/// Reads selected sensitive topics on demand. The results are ephemeral and preserve the
/// difference between a missing diary entry and an explicitly recorded observation.
@MainActor
enum TailoredKnowledgeCards {
    static func load(
        _ env: AppEnvironment, topics: Set<KnowledgeTopic>, sampleMode: Bool = SeedController.isDemoDataActive
    ) throws -> [KnowledgeCard] {
        guard env.profile.sensitiveModulesEnabled, topics.contains(where: \.isTailored) else { return [] }
        let now = env.now()
        let recent = now.addingTimeInterval(-84 * 86_400)
        let hidden = Set(env.profile.hiddenMetricIds)
        let showMedicationSleep = topics.contains(.medication) && !hidden.contains(MetricID.timeAsleep)
        let showCoughSleep = topics.contains(.symptoms) && !hidden.contains(MetricID.sleepAwake)
        let sources = try env.catalog.sources().filter { $0.status == .active }
        let sourceNames = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0.displayName) })

        var result: [KnowledgeCard] = []
        if topics.contains(.medication) || topics.contains(.symptoms) {
            let nights = showMedicationSleep || showCoughSleep ? completeNights(
                try env.measurements.sessions(kind: .sleepPrimary, from: recent, to: now),
                sources: Set(sourceNames.keys), now: now, sampleMode: sampleMode
            ) : []
            if topics.contains(.medication) {
                let regimens = try env.logging.regimens().filter {
                    $0.id.hasPrefix("demo-") == sampleMode && oneDailySlot($0.schedule)
                }
                let events = try env.logging.adherence(from: recent, to: now)
                result += medicationCards(regimens: regimens, events: events,
                                          nights: showMedicationSleep ? nights : [], names: sourceNames, now: now)
            }
            if showCoughSleep, !nights.isEmpty {
                let diary = try env.logging.symptoms(from: recent, to: now).filter {
                    $0.symptomId == "cough" && $0.id.hasPrefix("demo-") == sampleMode
                }
                if let card = coughCard(diary: diary, nights: nights, names: sourceNames) { result.append(card) }
            }
        }
        let cycleEnabled = topics.contains(.cycle) && env.profile.cycleModuleEnabled
        if !hidden.contains(MetricID.restingHeartRate), topics.contains(.illness) || cycleEnabled {
            let months = now.addingTimeInterval(-365 * 86_400)
            let readings = try env.measurements.intervalRecords(
                metricId: MetricID.restingHeartRate, from: cycleEnabled ? months : recent, to: now
            ).filter {
                sourceNames[$0.provenance.sourceId] != nil && good($0.provenance, sampleMode: sampleMode)
            }
            if topics.contains(.illness) {
                let statuses = try env.journal.statuses(overlapping: recent, to: now).filter {
                    $0.provenance.qualityFlags.contains(.sampleData) == sampleMode
                }
                if let card = illnessCard(statuses: statuses, readings: readings, names: sourceNames, now: now) {
                    result.append(card)
                }
            }
            if cycleEnabled {
                let periods = try CycleRecordRepository(sensitive: env.database.sensitive).liveRecords().filter {
                    $0.startAt >= months && $0.provenance.qualityFlags.contains(.sampleData) == sampleMode
                }
                if let card = cycleCard(periods: periods, readings: readings, names: sourceNames, now: now) {
                    result.append(card)
                }
            }
        }
        return result
    }

    private struct ReadingSource: Hashable {
        let sourceId: String
        let deviceId: String?
        let timeZone: String

        init(_ provenance: Provenance, timeZone: String) {
            sourceId = provenance.sourceId
            deviceId = provenance.deviceId
            self.timeZone = timeZone
        }
    }

    private struct Observation {
        let point: KnowledgePoint
        let source: ReadingSource
        let matchingKey: Int
        var sleepMinutes: Double? = nil
    }

    private struct Night {
        let session: Session
        let date: Date
        let evening: Date
        let minutes: Double
        let source: ReadingSource
    }

    private struct Dose {
        let event: AdherenceEvent
        let scheduled: Date
        let minutesFromSchedule: Double
    }

    private struct CycleComparison {
        let source: ReadingSource
        var before: [KnowledgePoint] = []
        var after: [KnowledgePoint] = []
    }

    private static func good(_ provenance: Provenance, sampleMode: Bool) -> Bool {
        let flags = provenance.qualityFlags
        return provenance.suppressedBy == nil && flags.contains(.sampleData) == sampleMode
            && !flags.contains(.artifactSuspected) && !flags.contains(.lowCoverage)
            && !flags.contains(.gapFilled)
    }

    private static func completeNights(
        _ sessions: [Session], sources: Set<String>, now: Date, sampleMode: Bool
    ) -> [Night] {
        let nights = sessions.compactMap { session -> Night? in
            guard session.endAt <= now, sources.contains(session.provenance.sourceId),
                  good(session.provenance, sampleMode: sampleMode),
                  TimeZone(identifier: session.tzId) != nil,
                  let asleep = session.detail.timeAsleepSeconds, asleep.isFinite,
                  asleep >= 3 * 3_600, asleep <= 13 * 3_600, asleep <= session.durationSeconds + 60 else { return nil }
            let calendar = DayAttribution.calendar(tz: session.tzId)
            let day = calendar.startOfDay(for: session.endAt)
            let hour = calendar.component(.hour, from: session.startAt)
            let midnight = calendar.startOfDay(for: session.startAt)
            guard hour >= 18 || hour < 6,
                  let evening = calendar.date(byAdding: .day, value: hour < 6 ? -1 : 0, to: midnight),
                  calendar.date(byAdding: .day, value: 1, to: evening) == day else { return nil }
            return Night(session: session, date: day, evening: evening, minutes: asleep / 60,
                         source: ReadingSource(session.provenance, timeZone: session.tzId))
        }
        // A single comparable primary sleep night per date. Split overnight sessions require
        // canonical rollups with stage lineage, so exclude them from these entry-level cards.
        return unique(nights, by: \.date).sorted { $0.date < $1.date }
    }

    private static func oneDailySlot(_ schedule: MedicationSchedule) -> Bool {
        if case let .daily(times) = schedule { return times.count == 1 }
        if case let .weekly(_, times) = schedule { return times.count == 1 }
        return false
    }

    private static func medicationCards(
        regimens: [MedicationRegimen], events: [AdherenceEvent], nights: [Night],
        names: [String: String], now: Date
    ) -> [KnowledgeCard] {
        let recent = now.addingTimeInterval(-14 * 86_400)
        let historical = now.addingTimeInterval(-42 * 86_400)
        let grouped = Dictionary(grouping: events, by: \.regimenId)
        // Choose the most recently logged eligible regimen before examining any sleep outcomes.
        let eligible = regimens.compactMap { regimen -> (MedicationRegimen, [Dose])? in
            let doses = doseLogs(grouped[regimen.id, default: []], regimen: regimen, now: now)
            guard doses.contains(where: { $0.scheduled >= recent }) else { return nil }
            return (regimen, doses)
        }.sorted { left, right in
            let a = left.1.last?.scheduled ?? .distantPast
            let b = right.1.last?.scheduled ?? .distantPast
            return a == b ? left.0.id < right.0.id : a > b
        }
        guard let (regimen, doses) = eligible.first else { return [] }
        let regimenLabel = [Optional(regimen.name), regimen.strength, regimen.form].compactMap { $0 }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        guard !regimenLabel.isEmpty else { return [] }

        var cards: [KnowledgeCard] = []
        let byEvening = Dictionary(grouping: nights, by: \.evening)
        let sleepMatches = doses.compactMap { dose -> (Dose, Observation)? in
            let calendar = DayAttribution.calendar(tz: dose.event.tzId)
            let date = calendar.startOfDay(for: dose.scheduled)
            guard let night = byEvening[date]?.first(where: { $0.session.tzId == dose.event.tzId }),
                  night.session.startAt > dose.event.occurredAt,
                  night.session.startAt.timeIntervalSince(dose.event.occurredAt) <= 18 * 3_600 else { return nil }
            let minute = calendar.component(.hour, from: dose.scheduled) * 60
                + calendar.component(.minute, from: dose.scheduled)
            let weekday = calendar.component(.weekday, from: date)
            return (dose, Observation(point: KnowledgePoint(date: night.date, value: night.minutes),
                                      source: night.source, matchingKey: weekday * 1_440 + minute))
        }
        let later = sleepMatches.filter { (90...360).contains($0.0.minutesFromSchedule) }.map(\.1)
        let near = sleepMatches.filter { abs($0.0.minutesFromSchedule) <= 30 }.map(\.1)
        if let paired = bestMatch(later, near),
           let evidence = KnowledgeComparison.evidence(
                current: KnowledgeGroup(label: .init(en: "Recorded 90–360 min later", ar: "سُجّلت بعد الموعد بـ٩٠–٣٦٠ دقيقة"), points: paired.current),
                comparison: KnowledgeGroup(label: .init(en: "Recorded near schedule", ar: "سُجّلت قرب الموعد"), points: paired.comparison),
                unit: .init(en: "min asleep", ar: "دقائق نوم"),
                source: sourceLabel(log: .init(en: "Dose log", ar: "سجل الجرعات"), reading: paired.source, names: names),
                context: .init(
                    en: "Compared matched weekdays for one scheduled medication using the same sleep source and time zone. The logged time is when you marked the dose as taken.",
                    ar: "تمت مقارنة أيام الأسبوع المتماثلة لدواء مجدول واحد باستخدام مصدر النوم والمنطقة الزمنية نفسيهما. وقت التسجيل هو وقت تأكيد تناول الجرعة."
                ), timeZoneID: paired.source.timeZone, regimenLabel: regimenLabel
           ), let change = delta(evidence, minimum: 25) {
            cards.append(KnowledgeCard(
                id: "B001", topic: .medication, rank: 1,
                title: .init(en: "Your sleep after a later dose log", ar: "نومك بعد تسجيل الجرعة متأخرًا"),
                summary: minutesDifference(change, more: .init(
                    en: "You slept {number} minutes more on nights after a later dose log.",
                    ar: "نمت {number} دقيقة أكثر في الليالي التالية لتسجيل الجرعة متأخرًا."),
                    less: .init(
                    en: "You slept {number} minutes less on nights after a later dose log.",
                    ar: "نمت {number} دقيقة أقل في الليالي التالية لتسجيل الجرعة متأخرًا.")),
                evidence: cappedEvidence(evidence)
            ))
        }

        // Pick one time zone before looking at outcomes so travel and schedule shifts cannot
        // supply a paired period of morning and evening urgency.
        let doseZones = Dictionary(grouping: doses.filter { $0.scheduled >= historical }, by: { $0.event.tzId })
        let localDoses = doseZones.sorted { left, right in
            left.value.count == right.value.count ? left.key < right.key : left.value.count > right.value.count
        }.first?.value ?? []
        let points: (Dose) -> KnowledgePoint = { dose in
            KnowledgePoint(date: DayAttribution.startOfDay(dose.scheduled, tz: dose.event.tzId),
                           value: abs(dose.minutesFromSchedule))
        }
        if let evidence = KnowledgeComparison.evidence(
            current: KnowledgeGroup(label: .init(en: "Most recent 14 days", ar: "آخر ١٤ يومًا"),
                                    points: localDoses.filter { $0.scheduled >= recent }.map(points)),
            comparison: KnowledgeGroup(label: .init(en: "Previous 28 days", ar: "الأيام الـ٢٨ السابقة"),
                                       points: localDoses.filter { $0.scheduled < recent }.map(points)),
            unit: .init(en: "min from schedule", ar: "دقائق عن الموعد"),
            source: .init(en: "Dose log", ar: "سجل الجرعات"),
            context: .init(
                en: "Each point is the time between the scheduled slot and marking it as taken for one medication. Days without a confirmation are absent.",
                ar: "تمثّل كل نقطة الوقت بين الموعد وتأكيد تناول جرعة دواء واحد. لا تظهر الأيام التي لم تُؤكّد فيها الجرعة."
            ), timeZoneID: localDoses.first?.event.tzId, regimenLabel: regimenLabel
        ), let change = delta(evidence, minimum: 20) {
            cards.append(KnowledgeCard(
                id: "B007", topic: .medication, rank: 7,
                title: .init(en: "How dose logging changed", ar: "كيف تغيّر توقيت تسجيل الجرعات"),
                summary: minutesDifference(change, more: .init(
                    en: "Your dose confirmations were {number} minutes farther from schedule in the recent period.",
                    ar: "ابتعد وقت تأكيد جرعاتك عن الموعد بمقدار {number} دقيقة في الفترة الأخيرة."),
                    less: .init(
                    en: "Your dose confirmations were {number} minutes closer to schedule in the recent period.",
                    ar: "اقترب وقت تأكيد جرعاتك من الموعد بمقدار {number} دقيقة في الفترة الأخيرة.")),
                evidence: evidence
            ))
        }
        return cards
    }

    private static func doseLogs(_ events: [AdherenceEvent], regimen: MedicationRegimen, now: Date) -> [Dose] {
        let all = events.compactMap { event -> Dose? in
            guard event.deletedAt == nil,
                  let scheduled = event.scheduledFor,
                  let zone = TimeZone(identifier: event.tzId),
                  scheduled >= max(regimen.startedAt, regimen.updatedAt), scheduled < now,
                  event.occurredAt <= now,
                  regimen.endedAt.map({ scheduled < $0 && event.occurredAt < $0 }) ?? true else { return nil }
            let calendar = DayAttribution.calendar(tz: zone.identifier)
            guard calendar.isDate(event.occurredAt, inSameDayAs: scheduled) else { return nil }
            let clock = calendar.dateComponents([.hour, .minute, .weekday], from: scheduled)
            guard let hour = clock.hour, let minute = clock.minute, let weekday = clock.weekday else { return nil }
            let isoWeekday = (weekday + 5) % 7 + 1
            let localTime = String(format: "%02d:%02d", hour, minute)
            let minutes = event.occurredAt.timeIntervalSince(scheduled) / 60
            guard regimen.schedule.dueTimes(onWeekday: isoWeekday).contains(localTime),
                  (-360...360).contains(minutes) else { return nil }
            return Dose(event: event, scheduled: scheduled, minutesFromSchedule: minutes)
        }
        return unique(all, by: { DayAttribution.localDayKey($0.scheduled, tz: $0.event.tzId) })
            .filter { $0.event.kind == .taken || $0.event.kind == .late }
            .sorted { $0.scheduled < $1.scheduled }
    }

    private static func coughCard(diary: [SymptomEntry], nights: [Night], names: [String: String]) -> KnowledgeCard? {
        guard diary.count >= 10 else { return nil }
        let ratings = nights.compactMap { night -> (Int, Observation)? in
            let session = night.session
            let staged = session.detail.stageSummarySeconds
            // Require actual stage coverage. Stage summary can omit the awake key when a
            // fully staged session contains no awake intervals; unknown stage gaps stay absent.
            let stages = [SleepStage.light, .deep, .rem]
            let asleepStaged = stages.reduce(0.0) { $0 + staged[$1.rawValue, default: 0] }
            let awake = staged[SleepStage.awake.rawValue, default: 0]
            let coverage = (awake + asleepStaged) / session.durationSeconds
            guard asleepStaged >= 0.85 * night.minutes * 60, awake >= 0,
                  (0.85...1.02).contains(coverage) else { return nil }
            let entries = diary.filter {
                $0.tzId == session.tzId && $0.occurredAt >= session.startAt && $0.occurredAt < session.endAt
            }
            guard let maxSeverity = entries.map(\.severity).max(), (0...10).contains(maxSeverity) else { return nil }
            return (maxSeverity, Observation(point: KnowledgePoint(date: night.date, value: awake / 60),
                                             source: night.source, matchingKey: 0, sleepMinutes: night.minutes))
        }
        let higher = ratings.filter { $0.0 >= 4 }.map(\.1)
        let lower = ratings.filter { $0.0 <= 2 }.map(\.1)
        guard let paired = bestMatch(higher, lower, maxSleepDifference: 90),
              let evidence = KnowledgeComparison.evidence(
                current: KnowledgeGroup(label: .init(en: "Cough rated 4 or higher", ar: "شدة السعال ٤ فأعلى"), points: paired.current),
                comparison: KnowledgeGroup(label: .init(en: "Cough rated 0–2", ar: "شدة السعال ٠–٢"), points: paired.comparison),
                unit: .init(en: "min awake", ar: "دقائق يقظة"),
                source: sourceLabel(log: .init(en: "Symptom diary", ar: "مذكرة الأعراض"), reading: paired.source, names: names),
                context: .init(
                    en: "Compared staged nights of similar sleep length from one source. Both groups contain a cough rating entered for a time during the sleep session.",
                    ar: "تمت مقارنة ليالٍ ذات مدة نوم متقاربة ومراحل نوم مسجّلة من مصدر واحد. تتضمن المجموعتان تقييمًا لشدة السعال أثناء جلسة النوم."
                ), timeZoneID: paired.source.timeZone
              ), let change = delta(evidence, minimum: 15) else { return nil }
        return KnowledgeCard(
            id: "B004", topic: .symptoms, rank: 4,
            title: .init(en: "Cough ratings and time awake", ar: "شدة السعال ووقت اليقظة"),
            summary: minutesDifference(change, more: .init(
                en: "Your sleep data showed {number} more awake minutes on nights with higher cough ratings.",
                ar: "أظهرت بيانات نومك {number} دقيقة يقظة إضافية في الليالي التي سجّلت فيها سعالًا أشد."),
                less: .init(
                en: "Your sleep data showed {number} fewer awake minutes on nights with higher cough ratings.",
                ar: "أظهرت بيانات نومك انخفاض وقت اليقظة بمقدار {number} دقيقة في الليالي التي سجّلت فيها سعالًا أشد.")),
            evidence: cappedEvidence(evidence)
        )
    }

    private static func illnessCard(
        statuses: [ContextStatus], readings: [IntervalRecord], names: [String: String], now: Date
    ) -> KnowledgeCard? {
        let recent = now.addingTimeInterval(-42 * 86_400)
        guard let status = statuses.filter({ status in
            status.kind == .illness && status.endAt.map { $0 <= now && $0 >= recent && $0 > status.startAt } == true
        }).sorted(by: { a, b in
            a.endAt == b.endAt ? a.id < b.id : (a.endAt ?? .distantPast) > (b.endAt ?? .distantPast)
        }).first,
              let end = status.endAt, end > status.startAt,
              TimeZone(identifier: status.tzId) != nil else { return nil }
        let calendar = DayAttribution.calendar(tz: status.tzId)
        let firstDay = calendar.startOfDay(for: status.startAt)
        let before = DayAttribution.addingDays(-28, to: firstDay, tz: status.tzId)
        let points = dailyPulse(readings).filter { $0.source.timeZone == status.tzId }
        let during = points.filter { reading in
            let date = reading.point.date
            let tomorrow = DayAttribution.addingDays(1, to: date, tz: status.tzId)
            return date >= status.startAt && tomorrow <= end
                && !statuses.contains { $0.id != status.id && $0.overlaps(from: date, to: tomorrow) }
        }
        let baseline = points.filter { reading in
            let date = reading.point.date
            let tomorrow = DayAttribution.addingDays(1, to: date, tz: status.tzId)
            return date >= before && date < firstDay
                && !statuses.contains { $0.overlaps(from: date, to: tomorrow) }
        }
        guard let paired = bestMatch(during, baseline, maxDaysApart: 42),
              let evidence = KnowledgeComparison.evidence(
                current: KnowledgeGroup(label: .init(en: "While feeling unwell", ar: "أثناء التوعّك"), points: paired.current),
                comparison: KnowledgeGroup(label: .init(en: "Earlier matched days", ar: "أيام سابقة مماثلة"), points: paired.comparison),
                unit: pulseUnit,
                source: sourceLabel(log: .init(en: "Journal", ar: "اليوميات"), reading: paired.source, names: names),
                context: .init(
                    en: "Uses full days within your most recent completed illness entry and matched weekdays from the four weeks before it. Days overlapping other logged circumstances are excluded.",
                    ar: "يستند إلى الأيام الكاملة من أحدث فترة توعّك مكتملة سجّلتها، ويقارنها بأيام الأسبوع المماثلة خلال الأسابيع الأربعة السابقة. استُبعدت الأيام المتداخلة مع ظروف أخرى سجّلتها."
                ), timeZoneID: paired.source.timeZone
              ), let change = delta(evidence, minimum: 4) else { return nil }
        return KnowledgeCard(
            id: "B015", topic: .illness, rank: 15,
            title: .init(en: "Resting pulse while you felt unwell", ar: "نبض الراحة أثناء التوعّك"),
            summary: pulseDifference(change, context: .init(
                en: "during the illness you logged", ar: "خلال فترة التوعّك التي سجّلتها")),
            evidence: cappedEvidence(evidence)
        )
    }

    private static func cycleCard(
        periods: [CycleRecord], readings: [IntervalRecord], names: [String: String], now: Date
    ) -> KnowledgeCard? {
        let bySource = Dictionary(grouping: dailyPulse(readings), by: \.source)
        let episodes = periods.filter { !$0.ongoing && $0.endAt != nil }.sorted { $0.startAt < $1.startAt }
        guard episodes.count >= 3, let latest = episodes.last,
              latest.startAt >= now.addingTimeInterval(-100 * 86_400) else { return nil }
        var candidates: [CycleComparison] = []
        for (source, daily) in bySource {
            let lookup: [Date: Double] = Dictionary(uniqueKeysWithValues: daily.map { ($0.point.date, $0.point.value) })
            candidates.append(cycleComparison(source, periods: periods, episodes: episodes, readings: lookup, now: now))
        }
        candidates.sort { lhs, rhs in
            lhs.before.count == rhs.before.count
                ? precedes(lhs.source, rhs.source)
                : lhs.before.count > rhs.before.count
        }
        guard let match = candidates.first,
              let evidence = KnowledgeComparison.evidence(
                current: KnowledgeGroup(label: .init(en: "3 days before period", ar: "الأيام الثلاثة قبل الدورة"), points: match.before),
                comparison: KnowledgeGroup(label: .init(en: "Days 5–7 of cycle", ar: "الأيام ٥–٧ من الدورة"), points: match.after),
                unit: pulseUnit,
                source: sourceLabel(log: .init(en: "Period log", ar: "سجل الدورة الشهرية"), reading: match.source, names: names),
                context: .init(
                    en: "Each point summarizes three daily resting-pulse readings from the same cycle window. Both windows need all three readings from the same source.",
                    ar: "تلخّص كل نقطة ثلاث قراءات يومية لنبض الراحة في جزء محدّد من الدورة. تتطلب كل فترة القراءات الثلاث من المصدر نفسه."
                ),
                minimumPerGroup: 3,
                strongPerGroup: 6,
                timeZoneID: match.source.timeZone
              ), let change = delta(evidence, minimum: 3) else { return nil }
        let similarCount = zip(match.before, match.after).filter { pair in
            let difference = pair.0.value - pair.1.value
            return (change > 0 ? difference : -difference) >= 2
        }.count
        guard similarCount >= (match.before.count * 2 + 2) / 3 else { return nil }
        return KnowledgeCard(
            id: "B022", topic: .cycle, rank: 22,
            title: .init(en: "Resting pulse before your period", ar: "نبض الراحة قبل الدورة الشهرية"),
            summary: pulseDifference(change, context: .init(
                en: "in the days before your period than on days 5–7",
                ar: "في الأيام السابقة للدورة مقارنة بالأيام ٥–٧")),
            evidence: evidence
        )
    }

    private static func cycleComparison(
        _ source: ReadingSource, periods: [CycleRecord], episodes: [CycleRecord], readings: [Date: Double], now: Date
    ) -> CycleComparison {
        let calendar = DayAttribution.calendar(tz: source.timeZone)
        var comparison = CycleComparison(source: source)
        var usedDates: Set<Date> = []
        for period in episodes where period.provenance.measuredTimezone == source.timeZone {
            let start = calendar.startOfDay(for: period.startAt)
            let previous: [Date] = [-3, -2, -1].map { DayAttribution.addingDays($0, to: start, tz: source.timeZone) }
            let following: [Date] = [4, 5, 6].map { DayAttribution.addingDays($0, to: start, tz: source.timeZone) }
            let range = Set(previous).union(following)
            let beforeDay = previous[2]
            let afterDay = following[2]
            let overlappingPeriod = periods.contains { other in
                guard other.originalId != period.originalId else { return false }
                let onset = calendar.startOfDay(for: other.startAt)
                return onset >= previous[0] && onset <= afterDay
            }
            guard range.isDisjoint(with: usedDates), !overlappingPeriod,
                  DayAttribution.addingDays(1, to: afterDay, tz: source.timeZone) <= now else { continue }
            let beforePulse: [Double] = previous.compactMap { readings[$0] }.sorted()
            let afterPulse: [Double] = following.compactMap { readings[$0] }.sorted()
            guard beforePulse.count == 3, afterPulse.count == 3 else { continue }
            comparison.before.append(KnowledgePoint(date: beforeDay, value: beforePulse[1]))
            comparison.after.append(KnowledgePoint(date: afterDay, value: afterPulse[1]))
            usedDates.formUnion(range)
        }
        return comparison
    }

    private static func dailyPulse(_ readings: [IntervalRecord]) -> [Observation] {
        let records = readings.compactMap { record -> Observation? in
            guard (25...220).contains(record.value), record.aggregation == .mean, record.coverage >= 0.8,
                  TimeZone(identifier: record.tzId) != nil else { return nil }
            let calendar = DayAttribution.calendar(tz: record.tzId)
            let localDay = calendar.startOfDay(for: record.startAt)
            let weekday = calendar.component(.weekday, from: localDay)
            return Observation(point: KnowledgePoint(date: localDay, value: record.value),
                               source: ReadingSource(record.provenance, timeZone: record.tzId), matchingKey: weekday)
        }
        return Dictionary(grouping: records, by: \.source).values.flatMap {
            unique($0, by: \.point.date)
        }.sorted { $0.point.date < $1.point.date }
    }

    private static func bestMatch(
        _ current: [Observation], _ comparison: [Observation], maxDaysApart: Double = 28,
        maxSleepDifference: Double? = nil
    ) -> (source: ReadingSource, current: [KnowledgePoint], comparison: [KnowledgePoint])? {
        let currentSources = Dictionary(grouping: current, by: \.source)
        let comparisonSources = Dictionary(grouping: comparison, by: \.source)
        let matches = currentSources.compactMap { source, observations -> (ReadingSource, [KnowledgePoint], [KnowledgePoint])? in
            guard let other = comparisonSources[source] else { return nil }
            var available = other.sorted { $0.point.date < $1.point.date }
            var a: [KnowledgePoint] = []
            var b: [KnowledgePoint] = []
            let maxSeconds = maxDaysApart * 86_400 + 3_600 // Allow a single DST offset across matching dates.
            for observation in observations.sorted(by: { $0.point.date < $1.point.date }) {
                let date = observation.point.date
                let index = available.indices.filter { index in
                    let candidate = available[index]
                    guard candidate.matchingKey == observation.matchingKey,
                          abs(candidate.point.date.timeIntervalSince(date)) <= maxSeconds else { return false }
                    guard let maxSleepDifference else { return true }
                    guard let first = observation.sleepMinutes, let second = candidate.sleepMinutes else { return false }
                    return abs(first - second) <= maxSleepDifference
                }.min { left, right in
                    abs(available[left].point.date.timeIntervalSince(date))
                        < abs(available[right].point.date.timeIntervalSince(date))
                }
                guard let index else { continue }
                a.append(observation.point)
                b.append(available.remove(at: index).point)
            }
            return (source, a, b)
        }
        // Choose by comparable coverage (and a stable source tie-breaker), before using values.
        return matches.sorted { lhs, rhs in
            lhs.1.count == rhs.1.count ? precedes(lhs.0, rhs.0) : lhs.1.count > rhs.1.count
        }.first
    }

    private static func precedes(_ a: ReadingSource, _ b: ReadingSource) -> Bool {
        (a.sourceId, a.deviceId ?? "", a.timeZone) < (b.sourceId, b.deviceId ?? "", b.timeZone)
    }

    private static func unique<Item, Key: Hashable>(_ values: [Item], by key: (Item) -> Key) -> [Item] {
        Dictionary(grouping: values, by: key).values.compactMap { $0.count == 1 ? $0.first : nil }
    }

    private static var pulseUnit: LocalizedString { .init(en: "bpm", ar: "نبضة/دقيقة") }

    private static func sourceLabel(log: LocalizedString, reading: ReadingSource, names: [String: String]) -> LocalizedString {
        guard let name = names[reading.sourceId] else { return log }
        return .init(en: "\(log.en) · \(name)", ar: "\(log.ar) · \(name)")
    }

    private static func delta(_ evidence: KnowledgeEvidence, minimum: Double) -> Double? {
        guard let current = evidence.current.median, let comparison = evidence.comparison.median,
              abs(current - comparison) >= minimum else { return nil }
        return current - comparison
    }

    private static func cappedEvidence(_ evidence: KnowledgeEvidence) -> KnowledgeEvidence {
        // Exact temporal coincidence cannot establish a cause. Even repeated results for
        // these retrospective cohorts can reflect unrecorded context or selection effects.
        KnowledgeEvidence(current: evidence.current, comparison: evidence.comparison, confidence: .moderate,
                          unit: evidence.unit, source: evidence.source, context: evidence.context,
                          timeZoneID: evidence.timeZoneID, regimenLabel: evidence.regimenLabel)
    }

    private static func minutesDifference(_ difference: Double, more: LocalizedString, less: LocalizedString) -> LocalizedString {
        let template = difference > 0 ? more : less
        let value = Int(abs(difference).rounded())
        return .init(
            en: template.en.replacingOccurrences(of: "{number}", with: value.formatted(.number.locale(AppLanguage.en.locale))),
            ar: template.ar.replacingOccurrences(of: "{number}", with: value.formatted(.number.locale(AppLanguage.ar.locale)))
        )
    }

    private static func pulseDifference(_ change: Double, context: LocalizedString) -> LocalizedString {
        minutesDifference(change, more: .init(
            en: "Your resting pulse was {number} bpm higher \(context.en).",
            ar: "كان نبض الراحة أعلى بمقدار {number} نبضة في الدقيقة \(context.ar)."),
            less: .init(
            en: "Your resting pulse was {number} bpm lower \(context.en).",
            ar: "كان نبض الراحة أقل بمقدار {number} نبضة في الدقيقة \(context.ar)."))
    }
}
