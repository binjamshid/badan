import Foundation

extension GeneralKnowledgeCards {
    private static let clockOffset = LocalizedString(en: "min from reference time", ar: "دقيقة عن الوقت المرجعي")
    private static let stepCount = LocalizedString(en: "steps", ar: "خطوة")

    static let sleepStartRule = Rule(
        id: "general.sleep-onset-shift", rank: 13, topic: .sleep,
        title: .init(en: "When your sleep started", ar: "متى بدأ نومك؟"),
        unit: clockOffset, minimumDifference: 25, clockShift: true,
        context: .init(en: "The reference time is the middle recorded sleep start in the earlier period. Positive values are later. Negative values are earlier.",
                       ar: "الوقت المرجعي هو وسيط بدايات النوم المسجّلة في الفترة السابقة. تشير القيم الموجبة إلى وقت متأخر، والسالبة إلى وقت أبكر."),
        increase: .init(en: "You typically fell asleep {n} minutes later in this seven-day window.",
                        ar: "بدأ نومك عادة متأخرًا بـ{n} دقيقة خلال هذه الأيام السبعة."),
        decrease: .init(en: "You typically fell asleep {n} minutes earlier in this seven-day window.",
                        ar: "بدأ نومك عادة أبكر بـ{n} دقيقة خلال هذه الأيام السبعة."))

    static let sleepEndRule = Rule(
        id: "general.sleep-end-shift", rank: 14, topic: .sleep,
        title: .init(en: "When your sleep ended", ar: "متى انتهى نومك؟"),
        unit: clockOffset, minimumDifference: 25, clockShift: true,
        context: .init(en: "The reference time is the middle recorded sleep end in the earlier period. Positive values are later. Negative values are earlier.",
                       ar: "الوقت المرجعي هو وسيط أوقات انتهاء النوم المسجّلة في الفترة السابقة. تشير القيم الموجبة إلى وقت متأخر، والسالبة إلى وقت أبكر."),
        increase: .init(en: "Your recorded sleep typically ended {n} minutes later in this seven-day window.",
                        ar: "انتهى نومك المسجّل عادة متأخرًا بـ{n} دقيقة خلال هذه الأيام السبعة."),
        decrease: .init(en: "Your recorded sleep typically ended {n} minutes earlier in this seven-day window.",
                        ar: "انتهى نومك المسجّل عادة أبكر بـ{n} دقيقة خلال هذه الأيام السبعة."))

    static let distanceRule = Rule(
        id: "general.walk-run-distance", rank: 33, topic: .movement,
        title: .init(en: "Distance covered on foot", ar: "المسافة التي قطعتها سيرًا"),
        unit: .init(en: "km", ar: "كم"), minimumDifference: 0.8, minimumRelativeDifference: 0.12, fractionalDigits: 1,
        context: .init(en: "This uses recorded daily walking and running distance. Days with missing distance are excluded.",
                       ar: "تستخدم البطاقة المسافة اليومية المسجّلة للمشي والركض. تُستبعد الأيام التي تفتقر إلى قراءة للمسافة."),
        increase: .init(en: "You recorded {n} km more walking and running distance on a typical day in this seven-day window.",
                        ar: "سجّلت عادة {n} كم إضافية من المشي والركض يوميًا خلال هذه الأيام السبعة."),
        decrease: .init(en: "You recorded {n} km less walking and running distance on a typical day in this seven-day window.",
                        ar: "سجّلت عادة {n} كم أقل من المشي والركض يوميًا خلال هذه الأيام السبعة."))

    static let exerciseRule = Rule(
        id: "general.exercise-minutes", rank: 23, topic: .movement,
        title: .init(en: "Your recorded exercise minutes", ar: "دقائق تمرينك المسجّلة"),
        unit: minutes, minimumDifference: 10, minimumRelativeDifference: 0.2,
        context: .init(en: "This compares complete daily exercise totals recorded by the same source. Days without a positive recorded total are left out.",
                       ar: "تقارن البطاقة إجماليات التمرين اليومية المكتملة من المصدر نفسه. تُستبعد الأيام التي لا تتضمن إجماليًا مسجّلًا موجبًا."),
        increase: .init(en: "On days with recorded exercise, the typical total rose by {n} minutes in this seven-day window.",
                        ar: "في أيام التمرين المسجّل، زاد الإجمالي المعتاد بـ{n} دقيقة خلال هذه الأيام السبعة."),
        decrease: .init(en: "On days with recorded exercise, the typical total fell by {n} minutes in this seven-day window.",
                        ar: "في أيام التمرين المسجّل، انخفض الإجمالي المعتاد بـ{n} دقيقة خلال هذه الأيام السبعة."))

    static let workoutRule = Rule(
        id: "general.logged-workout-duration", rank: 25, topic: .movement,
        title: .init(en: "Time in your logged workouts", ar: "وقت جلسات التمرين المسجّلة"),
        unit: minutes, minimumDifference: 12, minimumRelativeDifference: 0.2,
        context: .init(en: "Each point totals logged workout time from start to finish that day. The comparison excludes days without a logged session.",
                       ar: "تمثل كل نقطة إجمالي وقت جلسات التمرين المسجّلة من البداية إلى النهاية في ذلك اليوم. تُستبعد الأيام التي لم تُسجّل فيها جلسة."),
        increase: .init(en: "On days with workouts in your log, you recorded {n} minutes more on a typical day in this seven-day window.",
                        ar: "في الأيام التي سجّلت فيها جلسات تمرين، سجّلت عادة {n} دقيقة إضافية خلال هذه الأيام السبعة."),
        decrease: .init(en: "On days with workouts in your log, you recorded {n} minutes less on a typical day in this seven-day window.",
                        ar: "في الأيام التي سجّلت فيها جلسات تمرين، سجّلت عادة {n} دقيقة أقل خلال هذه الأيام السبعة."))

    static let wakeConsistencyRule = Rule(
        id: "general.sleep-end-consistency", rank: 52, topic: .sleep,
        title: .init(en: "How steady your wake time was", ar: "مدى انتظام وقت استيقاظك"),
        unit: minutes, minimumDifference: 15, compareSpread: true,
        context: .init(en: "Each point shows how far the end of that night's recorded sleep was from the typical end in its own period.",
                       ar: "توضح كل نقطة الفارق بين نهاية النوم المسجّلة في تلك الليلة وموعد النهاية المعتاد في فترتها."),
        increase: .init(en: "The end of your sleep varied by {n} more minutes in this seven-day window.",
                        ar: "زاد تفاوت وقت انتهاء نومك بـ{n} دقيقة خلال هذه الأيام السبعة."),
        decrease: .init(en: "The end of your sleep varied by {n} fewer minutes in this seven-day window.",
                        ar: "قلّ تفاوت وقت انتهاء نومك بـ{n} دقيقة خلال هذه الأيام السبعة."))

    static let weekendSleepRule = Rule(
        id: "general.weekend-sleep-duration", rank: 10, topic: .sleep,
        title: .init(en: "How long you sleep on weekends", ar: "كم تنام في عطلة نهاية الأسبوع؟"),
        unit: minutes, minimumDifference: 30,
        context: .init(en: "Nights count on the day they end. Weekend days come from your device’s regional calendar. The comparison uses weeks with readings in both groups.",
                       ar: "تُحسب الليلة في اليوم الذي تنتهي فيه. تُحدَّد أيام عطلة نهاية الأسبوع بحسب تقويم منطقة جهازك. تستخدم المقارنة الأسابيع التي تتوفّر فيها قراءات للمجموعتين."),
        increase: .init(en: "Over the last six weeks, nights ending on a weekend day were typically {n} minutes longer.",
                        ar: "خلال الأسابيع الستة الأخيرة، كانت الليالي التي انتهت في أيام عطلة نهاية الأسبوع عادة أطول بـ{n} دقيقة."),
        decrease: .init(en: "Over the last six weeks, nights ending on a weekend day were typically {n} minutes shorter.",
                        ar: "خلال الأسابيع الستة الأخيرة، كانت الليالي التي انتهت في أيام عطلة نهاية الأسبوع عادة أقصر بـ{n} دقيقة."))

    static let weekendWakeRule = Rule(
        id: "general.weekend-wake-time", rank: 11, topic: .sleep,
        title: .init(en: "Your weekend wake time", ar: "وقت استيقاظك في عطلة نهاية الأسبوع"),
        unit: clockOffset, minimumDifference: 35, clockShift: true,
        context: .init(en: "Your device’s regional calendar determines the weekend. Values show minutes before or after your typical recorded sleep end on other days.",
                       ar: "يحدّد تقويم منطقة جهازك أيام عطلة نهاية الأسبوع. تعرض القيم عدد الدقائق قبل نهاية نومك المسجّلة المعتادة أو بعدها في الأيام الأخرى."),
        increase: .init(en: "During the last six weeks, your recorded sleep typically ended {n} minutes later on weekend days.",
                        ar: "خلال الأسابيع الستة الأخيرة، انتهى نومك المسجّل عادة متأخرًا بـ{n} دقيقة في أيام عطلة نهاية الأسبوع."),
        decrease: .init(en: "During the last six weeks, your recorded sleep typically ended {n} minutes earlier on weekend days.",
                        ar: "خلال الأسابيع الستة الأخيرة، انتهى نومك المسجّل عادة أبكر بـ{n} دقيقة في أيام عطلة نهاية الأسبوع."))

    static let weekendStepsRule = Rule(
        id: "general.weekend-steps", rank: 49, topic: .movement,
        title: .init(en: "How your weekend movement differs", ar: "كيف تختلف حركتك في عطلة نهاية الأسبوع؟"),
        unit: stepCount, minimumDifference: 900, minimumRelativeDifference: 0.12,
        context: .init(en: "Your device’s regional calendar determines the weekend. Weeks count only when both groups had step readings. Device wear can influence the result.",
                       ar: "يحدّد تقويم منطقة جهازك أيام عطلة نهاية الأسبوع. تدخل في المقارنة الأسابيع التي تتوفّر فيها قراءات الخطوات للمجموعتين. قد يؤثر ارتداء الجهاز في النتيجة."),
        increase: .init(en: "You recorded {n} more steps on a typical weekend day than on other days over the last six weeks.",
                        ar: "سجّلت عادة {n} خطوة إضافية في أيام عطلة نهاية الأسبوع مقارنةً بالأيام الأخرى خلال الأسابيع الستة الأخيرة."),
        decrease: .init(en: "You recorded {n} fewer steps on a typical weekend day than on other days over the last six weeks.",
                        ar: "سجّلت عادة {n} خطوة أقل في أيام عطلة نهاية الأسبوع مقارنةً بالأيام الأخرى خلال الأسابيع الستة الأخيرة."))

    static let weekendPulseRule = Rule(
        id: "general.weekend-resting-pulse", rank: 74, topic: .heart,
        title: .init(en: "Your resting pulse on weekends", ar: "نبض راحتك في عطلة نهاية الأسبوع"),
        unit: bpm, minimumDifference: 3,
        context: .init(en: "Your device’s regional calendar determines the weekend. The same source supplies both sets of readings. Sleep and activity can affect resting pulse.",
                       ar: "يحدّد تقويم منطقة جهازك أيام عطلة نهاية الأسبوع. تأتي قراءات المجموعتين من المصدر نفسه. قد يؤثر النوم والنشاط في نبض الراحة."),
        increase: .init(en: "Your resting pulse was typically {n} bpm higher on weekend days over the last six weeks.",
                        ar: "كان نبض راحتك عادة أعلى بـ{n} نبضة/دقيقة في أيام عطلة نهاية الأسبوع خلال الأسابيع الستة الأخيرة."),
        decrease: .init(en: "Your resting pulse was typically {n} bpm lower on weekend days over the last six weeks.",
                        ar: "كان نبض راحتك عادة أقل بـ{n} نبضة/دقيقة في أيام عطلة نهاية الأسبوع خلال الأسابيع الستة الأخيرة."))

    static let stepsSleepRule = ExposureRule(
        id: "general.steps-and-following-sleep", rank: 12,
        title: .init(en: "Prior-day steps and sleep length", ar: "خطوات اليوم السابق ومدة النوم"),
        labels: (.init(en: "Fewer previous-day steps", ar: "خطوات أقل في اليوم السابق"),
                 .init(en: "More previous-day steps", ar: "خطوات أكثر في اليوم السابق")),
        difference: 1_500, topic: .sleep, dependentTopics: [.movement], unit: minutes, outcomeDifference: 25,
        context: .init(en: "Nearby nights with the same weekday end were paired when the previous calendar day’s step totals differed by at least 1,500. Daily totals can vary with device wear.",
                       ar: "قورنت ليالٍ متقاربة انتهت في اليوم نفسه من الأسبوع، عندما اختلف إجمالي خطوات اليوم السابق بـ١٥٠٠ خطوة على الأقل. قد يختلف الإجمالي بحسب ارتداء الجهاز."),
        increase: .init(en: "Recorded sleep was typically {n} minutes longer in the group with fewer previous-day steps.",
                        ar: "كان النوم المسجّل عادة أطول بـ{n} دقيقة في المجموعة ذات الخطوات الأقل في اليوم السابق."),
        decrease: .init(en: "Recorded sleep was typically {n} minutes shorter in the group with fewer previous-day steps.",
                        ar: "كان النوم المسجّل عادة أقصر بـ{n} دقيقة في المجموعة ذات الخطوات الأقل في اليوم السابق."))

    static let sleepStepsRule = ExposureRule(
        id: "general.sleep-and-waking-day-steps", rank: 15,
        title: .init(en: "Your steps on shorter-sleep days", ar: "خطواتك في أيام النوم الأقصر"),
        labels: (.init(en: "Waking day of a shorter sleep", ar: "يوم الاستيقاظ من نوم أقصر"),
                 .init(en: "Waking day of a longer sleep", ar: "يوم الاستيقاظ من نوم أطول")),
        difference: 30, topic: .movement, dependentTopics: [.sleep], unit: stepCount, outcomeDifference: 950,
        context: .init(en: "Badan matched nearby dates on the same weekday when sleep ending that day differed by at least 30 minutes. Steps are the entire calendar day's recorded total.",
                       ar: "قارن بدن تواريخ متقاربة من اليوم نفسه في الأسبوع عندما اختلفت مدة النوم المنتهي في ذلك اليوم بـ٣٠ دقيقة على الأقل. تشمل الخطوات إجمالي اليوم التقويمي المسجّل."),
        increase: .init(en: "On days with shorter recorded sleep, you logged {n} more steps in the paired comparison.",
                        ar: "سجّلت {n} خطوة إضافية في الأيام ذات النوم المسجّل الأقصر في المقارنة."),
        decrease: .init(en: "On days with shorter recorded sleep, you logged {n} fewer steps in the paired comparison.",
                        ar: "سجّلت {n} خطوة أقل في الأيام ذات النوم المسجّل الأقصر في المقارنة."))

    static let workoutSleepRule = ExposureRule(
        id: "general.workout-time-and-sleep", rank: 22,
        title: .init(en: "Sleep after shorter or longer logged workouts", ar: "نومك بعد جلسات تمرين أقصر أو أطول"),
        labels: (.init(en: "After less workout time", ar: "بعد وقت تمرين أقصر"),
                 .init(en: "After more workout time", ar: "بعد وقت تمرين أطول")),
        difference: 20, topic: .sleep, dependentTopics: [.movement], unit: minutes, outcomeDifference: 25,
        context: .init(en: "Badan paired nearby nights ending on the same weekday. Both days had logged workouts ending before sleep, and their total session time differed by at least 20 minutes.",
                       ar: "قارن بدن ليالٍ متقاربة انتهت في اليوم نفسه من الأسبوع. في كلا اليومين جلسات تمرين مسجّلة انتهت قبل النوم، بفارق لا يقل عن ٢٠ دقيقة في إجمالي مدة الجلسات."),
        increase: .init(en: "After days with less logged workout time, your typical sleep was {n} minutes longer.",
                        ar: "بعد الأيام ذات وقت التمرين المسجّل الأقصر، كان نومك المعتاد أطول بـ{n} دقيقة."),
        decrease: .init(en: "After days with less logged workout time, your typical sleep was {n} minutes shorter.",
                        ar: "بعد الأيام ذات وقت التمرين المسجّل الأقصر، كان نومك المعتاد أقصر بـ{n} دقيقة."))

    static let workoutPulseRule = ExposureRule(
        id: "general.workout-time-and-next-day-pulse", rank: 28,
        title: .init(en: "Resting pulse after different workout days", ar: "نبض الراحة بعد أيام تمرين مختلفة"),
        labels: (.init(en: "After less workout time", ar: "بعد وقت تمرين أقصر"),
                 .init(en: "After more workout time", ar: "بعد وقت تمرين أطول")),
        difference: 20, dependentTopics: [.movement],
        context: .init(en: "Both groups have a logged workout on the preceding day. Matched days have the same weekday and at least a 20-minute difference in total workout time. Effort may also differ.",
                       ar: "تتضمّن المجموعتان تمرينًا مسجّلًا في اليوم السابق. قورنت أيام من اليوم نفسه في الأسبوع بفارق لا يقل عن ٢٠ دقيقة في إجمالي وقت التمرين. قد تختلف الشدة أيضًا."),
        increase: .init(en: "Your next-day resting pulse was typically {n} bpm higher after days with less logged workout time.",
                        ar: "كان نبض الراحة في اليوم التالي عادة أعلى بـ{n} نبضة/دقيقة بعد الأيام ذات وقت التمرين المسجّل الأقصر."),
        decrease: .init(en: "Your next-day resting pulse was typically {n} bpm lower after days with less logged workout time.",
                        ar: "كان نبض الراحة في اليوم التالي عادة أقل بـ{n} نبضة/دقيقة بعد الأيام ذات وقت التمرين المسجّل الأقصر."))

    static let fragmentedSleepPulseRule = ExposureRule(
        id: "general.awake-minutes-and-resting-pulse", rank: 26,
        title: .init(en: "Resting pulse after more time awake", ar: "نبض الراحة بعد قضاء وقت أطول مستيقظًا"),
        labels: (.init(en: "After less time awake", ar: "بعد وقت يقظة أقصر"),
                 .init(en: "After more time awake", ar: "بعد وقت يقظة أطول")),
        difference: 15, dependentTopics: [.sleep],
        context: .init(en: "The comparison uses the day’s resting pulse after two nearby nights that differed by at least 15 minutes of recorded time awake. Only nights with enough stage coverage count.",
                       ar: "تستخدم المقارنة نبض الراحة بعد ليلتين متقاربتين اختلفتا بـ١٥ دقيقة على الأقل في وقت اليقظة المسجّل. تُحتسب فقط الليالي ذات التغطية الكافية لمراحل النوم."),
        increase: .init(en: "Your resting pulse was typically {n} bpm higher after nights with less recorded time awake.",
                        ar: "كان نبض الراحة عادة أعلى بـ{n} نبضة/دقيقة بعد الليالي ذات وقت اليقظة المسجّل الأقصر."),
        decrease: .init(en: "Your resting pulse was typically {n} bpm lower after nights with less recorded time awake.",
                        ar: "كان نبض الراحة عادة أقل بـ{n} نبضة/دقيقة بعد الليالي ذات وقت اليقظة المسجّل الأقصر."))

    static let shortSleepBreathingRule = ExposureRule(
        id: "general.sleep-duration-and-breathing", rank: 45,
        title: .init(en: "Breathing on shorter and longer nights", ar: "تنفّسك في الليالي الأقصر والأطول"),
        labels: (.init(en: "Shorter nights", ar: "الليالي الأقصر"), .init(en: "Longer nights", ar: "الليالي الأطول")),
        difference: 30, topic: .breathing, dependentTopics: [.sleep],
        unit: .init(en: "breaths/min", ar: "نفس/دقيقة"), outcomeDifference: 0.7, fractionalDigits: 1,
        context: .init(en: "This compares nearby nights ending on the same weekday and differing by at least 30 minutes of sleep. It uses one typical breathing value from each night.",
                       ar: "تقارن البطاقة ليالي متقاربة انتهت في اليوم نفسه من الأسبوع واختلفت مدة نومها بـ٣٠ دقيقة على الأقل، وتستخدم قيمة التنفس المعتادة في كل ليلة."),
        increase: .init(en: "On shorter nights, typical recorded breathing was {n} breaths per minute faster in this comparison.",
                        ar: "في الليالي الأقصر، كان التنفس المسجّل المعتاد أسرع بـ{n} نفس/دقيقة في هذه المقارنة."),
        decrease: .init(en: "On shorter nights, typical recorded breathing was {n} breaths per minute slower in this comparison.",
                        ar: "في الليالي الأقصر، كان التنفس المسجّل المعتاد أبطأ بـ{n} نفس/دقيقة في هذه المقارنة."))
}
