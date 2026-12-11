import Foundation

struct KnowledgeBodyContext: Sendable {
    let meaning: LocalizedString
    let hypothesis: LocalizedString?
    let followUp: LocalizedString
    let companions: [KnowledgeCompanion]
    let sourceURL: URL?

    var companion: KnowledgeCompanion? { companions.first }
}

struct KnowledgeCompanion: Sendable {
    let signalName: LocalizedString
    let observation: LocalizedString
    let evidence: KnowledgeEvidence
}

/// A second, predefined comparison over the primary card's actual dates. A physiological
/// explanation remains a possibility, even when a second independently measured signal agrees.
enum KnowledgeBodyInterpretation {
    enum Signal: Hashable {
        case pulse, breathing, sleep, fatigue, steps

        var topic: KnowledgeTopic {
            switch self {
            case .pulse: .heart
            case .breathing: .breathing
            case .sleep: .sleep
            case .fatigue: .symptoms
            case .steps: .movement
            }
        }

        var unit: LocalizedString {
            switch self {
            case .pulse: .init(en: "bpm", ar: "نبضة/دقيقة")
            case .breathing: .init(en: "breaths/min", ar: "نفس/دقيقة")
            case .sleep: .init(en: "min", ar: "دقيقة")
            case .fatigue: .init(en: "points out of 10", ar: "نقاط من ١٠")
            case .steps: .init(en: "steps", ar: "خطوة")
            }
        }

        var name: LocalizedString {
            switch self {
            case .pulse: .init(en: "resting pulse", ar: "نبض الراحة")
            case .breathing: .init(en: "sleeping breathing rate", ar: "معدل التنفس أثناء النوم")
            case .sleep: .init(en: "sleep duration", ar: "مدة النوم")
            case .fatigue: .init(en: "daytime fatigue rating", ar: "تقييم التعب نهارًا")
            case .steps: .init(en: "recorded step count", ar: "عدد الخطوات المسجّلة")
            }
        }

        /// Display thresholds for a change big enough to summarize. They carry no clinical meaning.
        var threshold: Double {
            switch self {
            case .pulse, .fatigue: 2
            case .breathing: 0.6
            case .sleep: 25
            case .steps: 600
            }
        }
    }

    struct Series {
        let source: LocalizedString
        let points: [KnowledgePoint]
    }

    private struct Rule {
        let meaning: LocalizedString
        let followUp: LocalizedString
        let signals: [Signal]
        let sourceURL: URL?
    }

    static func apply(
        to cards: [KnowledgeCard],
        series: [Signal: [Series]] = [:],
        timeZoneID: String? = nil,
        hiddenTopics: Set<KnowledgeTopic> = []
    ) -> [KnowledgeCard] {
        cards.filter { $0.isVisible(hiding: hiddenTopics) }.map { original in
            guard let principal = original.evidence,
                  let recent = principal.current.median, let earlier = principal.comparison.median,
                  let rule = rule(for: original.id, increased: recent > earlier) else { return original }
            var card = original
            var companions: [KnowledgeCompanion] = []
            var hypothesis: LocalizedString?
            let sameZone = principal.timeZoneID.map { id in
                guard let originalZone = TimeZone(identifier: id),
                      let currentZone = timeZoneID.flatMap(TimeZone.init(identifier:)) else { return false }
                return originalZone == currentZone
            } ?? true
            if sameZone {
                for signal in rule.signals where !hiddenTopics.contains(signal.topic) {
                    guard let comparison = compare(principal: principal, signal: signal,
                                                   series: series[signal] ?? [], timeZoneID: timeZoneID) else { continue }
                    if companions.isEmpty,
                       primaryChangeHolds(principal, on: comparison.evidence, fullChange: recent - earlier) {
                        hypothesis = patternMeaning(cardID: card.id, increased: recent > earlier,
                                                    signal: signal, evidence: comparison.evidence)
                    }
                    companions.append(comparison)
                    if companions.count == 2 { break }
                }
            }
            card.bodyContext = KnowledgeBodyContext(meaning: rule.meaning, hypothesis: hypothesis, followUp: rule.followUp,
                                                    companions: companions, sourceURL: rule.sourceURL)
            return card
        }
    }

    private static func compare(principal: KnowledgeEvidence, signal: Signal,
                                series: [Series], timeZoneID: String?) -> KnowledgeCompanion? {
        let currentDates = Set(principal.current.points.map(\.date))
        let earlierDates = Set(principal.comparison.points.map(\.date))
        guard currentDates.isDisjoint(with: earlierDates) else { return nil }

        // Use the stable input order to break ties. Choose by coverage before checking values.
        let candidates = series.enumerated().compactMap { index, candidate -> (Int, KnowledgeEvidence)? in
            let current = candidate.points.filter { currentDates.contains($0.date) }
            let earlier = candidate.points.filter { earlierDates.contains($0.date) }
            guard let evidence = KnowledgeComparison.evidence(
                current: .init(label: principal.current.label, points: current),
                comparison: .init(label: principal.comparison.label, points: earlier),
                unit: signal.unit, source: candidate.source,
                context: signal == .fatigue ? fatigueContext : matchingContext,
                strongPerGroup: 8, timeZoneID: timeZoneID
            ), covers(evidence.current.points.count, of: currentDates.count),
               covers(evidence.comparison.points.count, of: earlierDates.count) else { return nil }
            return (index, evidence)
        }
        let chosen = candidates.max { a, b in
            let coverageA = a.1.current.points.count + a.1.comparison.points.count
            let coverageB = b.1.current.points.count + b.1.comparison.points.count
            return coverageA == coverageB ? a.0 > b.0 : coverageA < coverageB
        }?.1
        guard let evidence = chosen, let current = evidence.current.median, let previous = evidence.comparison.median else {
            return nil
        }
        let difference = current - previous
        let english: String
        let arabic: String
        if abs(difference) < signal.threshold {
            english = "Typical \(signal.name.en) was similar across the two groups."
            arabic = "كانت القيمة المعتادة لـ\(signal.name.ar) متقاربة بين المجموعتين."
        } else {
            let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(signal == .breathing ? 1 : 0))
            let enNumber = abs(difference).formatted(style.locale(AppLanguage.en.locale))
            let arNumber = abs(difference).formatted(style.locale(AppLanguage.ar.locale))
            let direction = difference > 0 ? LocalizedString(en: "higher", ar: "أعلى") : .init(en: "lower", ar: "أقل")
            english = "In the same comparison, \(signal.name.en) was \(enNumber) \(signal.unit.en) \(direction.en) on dates with both readings."
            arabic = "في المقارنة نفسها، كانت القيمة المعتادة لـ\(signal.name.ar) \(direction.ar) بـ\(arNumber) \(signal.unit.ar) في التواريخ التي تتوفر فيها القراءتان."
        }
        return .init(signalName: signal.name, observation: .init(en: english, ar: arabic), evidence: evidence)
    }

    private static func covers(_ count: Int, of dates: Int) -> Bool {
        count >= 5 && count * 10 >= dates * 7
    }

    private static let matchingContext = LocalizedString(
        en: "Badan used a single source for both groups and included dates with both readings.",
        ar: "استخدم بدن مصدرًا واحدًا للمجموعتين وأدرج التواريخ التي تتوفر فيها القراءتان.")
    private static let fatigueContext = LocalizedString(
        en: "Badan used days with a single fatigue rating between 10:00 and 18:00, after recorded sleep ended. Days without a rating are left out.",
        ar: "استخدم بدن الأيام التي سُجّل فيها تقييم واحد للتعب بين الساعة ١٠:٠٠ و١٨:٠٠ بعد انتهاء النوم المسجّل. استُبعدت الأيام التي لم يُسجّل فيها تقييم.")

    private static func primaryChangeHolds(_ primary: KnowledgeEvidence, on companion: KnowledgeEvidence,
                                           fullChange: Double) -> Bool {
        func median(_ group: KnowledgeGroup, on dates: KnowledgeGroup) -> Double? {
            let matched = Set(dates.points.map(\.date))
            return KnowledgeGroup(label: group.label, points: group.points.filter { matched.contains($0.date) }).median
        }
        guard let current = median(primary.current, on: companion.current),
              let earlier = median(primary.comparison, on: companion.comparison) else { return false }
        let matchedChange = current - earlier
        return abs(matchedChange) >= abs(fullChange) / 2 && (matchedChange > 0) == (fullChange > 0)
    }

    private static func patternMeaning(cardID: String, increased: Bool, signal: Signal,
                                       evidence: KnowledgeEvidence) -> LocalizedString? {
        if signal == .fatigue {
            return fatigueMeaning(primaryIncreased: increased, cardID: cardID, evidence: evidence)
        }
        guard let current = evidence.current.median, let previous = evidence.comparison.median else { return nil }
        let secondaryChange = current - previous
        guard abs(secondaryChange) >= signal.threshold else { return nil }
        switch (cardID, signal) {
        case ("general.sleep-duration", .pulse), ("general.weekend-sleep-duration", .pulse),
             ("general.steps-and-following-sleep", .pulse), ("general.workout-time-and-sleep", .pulse), ("B001", .pulse):
            guard !increased, secondaryChange > 0 else { return nil }
            return .init(en: "Shorter sleep and faster resting pulse occurred together on days with both readings. See if the pattern repeats.",
                         ar: "تزامن النوم الأقصر وارتفاع نبض الراحة في الأيام التي تتوفر فيها القراءتان. راقب ما إذا كان النمط يتكرر.")
        case ("general.resting-pulse", .breathing), ("general.weekend-resting-pulse", .breathing),
             ("general.breathing-during-sleep", .pulse), ("general.sleep-duration-and-breathing", .pulse),
             ("B015", .breathing):
            guard increased == (secondaryChange > 0) else { return nil }
            return .init(en: "Both readings changed in the same direction. Look for a shared change, such as a different sleep routine or a period when you felt unwell.",
                         ar: "تغيّرت القراءتان في الاتجاه نفسه. ابحث عن تغيّر مشترك مثل اختلاف روتين النوم أو فترة شعرت فيها بالتوعّك.")
        case ("general.resting-pulse", .sleep):
            guard increased, secondaryChange < 0 else { return nil }
            return .init(en: "Your faster resting pulse coincided with shorter sleep. See if both shift together again on comparable days.",
                         ar: "تزامن ارتفاع نبض راحتك مع نوم أقصر. راقب ما إذا كانا يتغيّران معًا مجددًا في أيام مماثلة.")
        default:
            return nil
        }
    }

    private static func fatigueMeaning(primaryIncreased: Bool, cardID: String, evidence: KnowledgeEvidence) -> LocalizedString {
        guard let current = evidence.current.median, let previous = evidence.comparison.median else { return checkAlertness }
        let change = current - previous
        if abs(change) < Signal.fatigue.threshold {
            return .init(en: "Your ratings suggest you felt similarly tired in both groups. Sleep duration tells only part of that story.",
                         ar: "تشير تقييماتك إلى أن التعب كان متقاربًا في المجموعتين. تصف مدة النوم جزءًا فقط من الصورة.")
        }
        let lessRest: Bool
        switch cardID {
        case "general.awake-during-sleep", "B004": lessRest = primaryIncreased
        case "general.pulse-after-short-sleep", "general.sleep-and-waking-day-steps": lessRest = true
        default: lessRest = !primaryIncreased
        }
        if (change > 0) == lessRest {
            return .init(en: "Your ratings moved in the expected direction. The differences in sleep may be one part of how tired you felt.",
                         ar: "تغيّرت تقييماتك في الاتجاه المتوقع. قد تكون فروق النوم أحد العوامل المرتبطة بمقدار التعب الذي شعرت به.")
        }
        return .init(en: "Your fatigue ratings moved the other way. Look at how you felt alongside how you slept.",
                     ar: "تغيّرت تقييمات التعب في الاتجاه الآخر. انظر إلى شعورك إلى جانب سجل نومك.")
    }

    private static let sleepSource = URL(string: "https://www.nhlbi.nih.gov/health/sleep-deprivation/health-effects")
    private static let pulseSource = URL(string: "https://www.heart.org/en/health-topics/high-blood-pressure/the-facts-about-high-blood-pressure/all-about-heart-rate-pulse")
    private static let vitalsSource = URL(string: "https://support.apple.com/en-mn/120142")
    private static let hrvSource = URL(string: "https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/heartratevariabilitysdnn")

    private static let checkAlertness = LocalizedString(
        en: "Notice whether you feel less alert or more tired after similar nights.",
        ar: "لاحظ إن كنت تشعر بتعب أكثر أو يقظة أقل بعد ليالٍ مماثلة.")
    private static let checkRoutine = LocalizedString(
        en: "Check whether changes in sleep, activity, or routine occurred on these dates.",
        ar: "تحقّق من حدوث تغيّرات في النوم أو النشاط أو الروتين في هذه التواريخ.")

    private static func rule(for id: String, increased: Bool) -> Rule? {
        switch id {
        case "general.sleep-duration", "general.weekend-sleep-duration", "general.steps-and-following-sleep",
             "general.workout-time-and-sleep", "B001":
            let meaning = increased
                ? LocalizedString(en: "More time asleep can help you feel more alert the next day. How often you woke can also matter.",
                                  ar: "قد يساعدك النوم مدة أطول على الشعور بيقظة أكبر في اليوم التالي. وقد يؤثر عدد مرات الاستيقاظ أيضًا.")
                : .init(en: "Shorter sleep may show up as lower daytime energy, less focus, or slower reactions.",
                        ar: "قد يظهر النوم الأقصر في صورة طاقة أقل نهارًا أو تركيز أضعف أو ردود فعل أبطأ.")
            let followUp = id == "B001"
                ? LocalizedString(en: "If the pattern repeats, bring the log times and sleep history to your prescriber.",
                                  ar: "إذا تكرر النمط، شارك أوقات التسجيل وسجل النوم مع الطبيب الذي وصف الدواء.")
                : checkAlertness
            return .init(meaning: meaning, followUp: followUp, signals: [.fatigue, .pulse], sourceURL: sleepSource)
        case "general.awake-during-sleep", "B004":
            let meaning = increased
                ? LocalizedString(en: "More interrupted sleep can leave you feeling less refreshed, even with similar time asleep.",
                                  ar: "قد يجعلك النوم المتقطع تشعر براحة أقل، حتى عندما تكون مدة النوم متقاربة.")
                : .init(en: "More continuous sleep may feel more refreshing when you wake up.",
                        ar: "قد يجعلك النوم الأكثر استمرارية تشعر براحة أكبر عند الاستيقاظ.")
            return .init(meaning: meaning, followUp: checkAlertness, signals: [.fatigue, .sleep], sourceURL: sleepSource)
        case "general.resting-pulse", "general.pulse-after-short-sleep", "general.steps-and-pulse",
             "general.weekend-resting-pulse", "general.workout-time-and-next-day-pulse",
             "general.awake-minutes-and-resting-pulse", "B015":
            let meaning = LocalizedString(
                en: "Resting pulse reflects how fast your heart was beating at rest. Sleep, recent activity, and illness can all play a part.",
                ar: "يعكس نبض الراحة سرعة ضربات قلبك أثناء الراحة. قد يسهم النوم والنشاط الأخير والمرض في تغيّره.")
            let signals: [Signal]
            switch id {
            case "general.pulse-after-short-sleep": signals = [.fatigue, .breathing]
            case "general.steps-and-pulse", "general.workout-time-and-next-day-pulse",
                 "general.awake-minutes-and-resting-pulse": signals = [.sleep]
            case "B015": signals = [.breathing]
            default: signals = [.breathing, .sleep]
            }
            return .init(meaning: meaning, followUp: checkRoutine, signals: signals, sourceURL: pulseSource)
        case "general.breathing-during-sleep", "general.sleep-duration-and-breathing":
            return .init(meaning: .init(en: "Your breathing pace during sleep can shift with changes such as illness or sleeping at a different elevation.",
                                        ar: "قد تتغيّر وتيرة تنفّسك أثناء النوم مع المرض أو النوم على ارتفاع مختلف."),
                         followUp: checkRoutine, signals: [.pulse], sourceURL: vitalsSource)
        case "general.recorded-steps", "general.flights-climbed", "general.walk-run-distance", "general.weekend-steps":
            return .init(meaning: .init(en: "Walking and climbing ask your legs to do work and your heart to deliver blood to those muscles.",
                                        ar: "يحتاج المشي وصعود الدرج إلى عمل عضلات ساقيك وإيصال الدم إليها من قلبك."),
                         followUp: .init(en: "Compare similar days to see whether your movement and resting pulse changed together.",
                                         ar: "قارن أيامًا متشابهة لمعرفة إن كانت حركتك ونبض راحتك قد تغيّرا معًا."),
                         signals: id == "general.flights-climbed" ? [.steps, .pulse] : [.pulse], sourceURL: pulseSource)
        case "general.exercise-minutes", "general.logged-workout-duration":
            return .init(meaning: .init(en: "Active muscles need more oxygen during exercise. The duration tells you how long you moved, while intensity also changes the effort your body feels.",
                                        ar: "تحتاج العضلات النشطة إلى أكسجين أكثر أثناء التمرين. توضّح المدة كم تحرّكت، وتؤثر الشدة أيضًا في مقدار الجهد الذي تشعر به."),
                         followUp: .init(en: "Look at days with similar workouts to see whether your sleep or resting pulse shifted as well.",
                                         ar: "انظر إلى الأيام ذات التمارين المتشابهة لمعرفة إن كان نومك أو نبض راحتك قد تغيّر أيضًا."),
                         signals: [.pulse, .sleep], sourceURL: pulseSource)
        case "general.sleep-and-waking-day-steps":
            return .init(meaning: .init(en: "Shorter sleep can affect daytime alertness. Changes in recorded steps can also reflect what you had planned that day.",
                                        ar: "قد يؤثر النوم الأقصر في اليقظة نهارًا. وقد تعكس الخطوات المسجّلة أيضًا ما كان مخطّطًا لذلك اليوم."),
                         followUp: checkAlertness, signals: [.fatigue, .pulse], sourceURL: sleepSource)
        case "general.sleep-start-consistency", "general.sleep-end-consistency", "general.sleep-onset-shift",
             "general.sleep-end-shift", "general.weekend-wake-time":
            return .init(meaning: .init(en: "A steadier sleep schedule can help your body anticipate when to wind down and when to wake.",
                                        ar: "قد يساعد انتظام مواعيد النوم جسمك على توقّع وقت الاسترخاء ووقت الاستيقاظ."),
                         followUp: checkAlertness, signals: [.sleep], sourceURL: sleepSource)
        case "general.hrv-during-sleep":
            return .init(meaning: .init(en: "The spacing between heartbeats naturally varies. A consistent change while sleeping gives you context alongside resting pulse and sleep length.",
                                        ar: "تتباين الفواصل بين ضربات القلب طبيعيًا. يضيف تغيّرها المتكرر أثناء النوم سياقًا إلى نبض الراحة ومدة النوم."),
                         followUp: checkRoutine, signals: [.pulse], sourceURL: hrvSource)
        case "B022":
            return .init(meaning: .init(en: "A recurring change near your period can help you recognize when your pulse differs from your own usual range.",
                                        ar: "قد يساعدك تغيّر متكرر قرب موعد الدورة على معرفة متى يختلف نبضك عن نطاقك المعتاد."),
                         followUp: .init(en: "Compare the same days in future cycles to see whether the pattern repeats.",
                                         ar: "قارن الأيام نفسها في الدورات القادمة لمعرفة إن كان النمط سيتكرر."),
                         signals: [], sourceURL: nil)
        case "B007":
            return .init(meaning: .init(en: "This pattern describes when you logged your dose. To explore how you felt, compare the log with sleep or symptom records.",
                                        ar: "يصف هذا النمط متى سجّلت جرعتك. لمعرفة كيف شعرت، قارن السجل بسجلات النوم أو الأعراض."),
                         followUp: .init(en: "If remembering doses is becoming difficult, share the timing history with your prescriber.",
                                         ar: "إذا أصبح تذكّر الجرعات صعبًا، شارك سجل التوقيت مع الطبيب الذي وصف الدواء."),
                         signals: [], sourceURL: nil)
        default:
            return nil
        }
    }
}
