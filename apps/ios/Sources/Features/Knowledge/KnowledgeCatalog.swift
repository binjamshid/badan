import Foundation

/// Source-linked education has no comparison evidence and never asserts a person's measurements.
enum KnowledgeCatalog {
    static let education: [KnowledgeCard] = [
        card("sleep-duration", .sleep, 1, "Why a night got shorter", "لماذا قصرت مدة نومك؟",
             "A shorter night can come from falling asleep later, waking earlier, or spending more time awake in between. Badan compares each part when there’s enough history.",
             "قد تقصر مدة النوم بسبب تأخّر بدايته أو الاستيقاظ مبكرًا أو قضاء وقت أطول مستيقظًا خلال الليل. يقارن بدن كل جزء عندما تتوفّر بيانات كافية.",
             sleep),
        card("overnight-pulse", .heart, 2, "Start with your usual range", "ابدأ بنطاقك المعتاد",
             "Overnight pulse can vary with factors such as elevation, alcohol, illness, and medication. Several nights measured the same way give you more context than one reading.",
             "قد يتغيّر نبضك الليلي مع عوامل مثل الارتفاع والكحول والمرض والأدوية. تمنحك عدة ليالٍ قِيست بالطريقة نفسها سياقًا أوسع من قراءة واحدة.",
             vitals),
        card("breathing", .breathing, 3, "Breaths per minute while you sleep", "عدد الأنفاس في الدقيقة أثناء النوم",
             "Sleeping breathing rate is based on the periods your watch recorded. A comparison is more meaningful when both periods include enough nights with readings.",
             "يعتمد معدل التنفس أثناء النوم على الفترات التي سجّلتها ساعتك. تكون المقارنة أوضح عندما تتوفّر قراءات لعدد كافٍ من الليالي في الفترتين.",
             sleep),
        card("movement", .movement, 4, "What your step history includes", "ما الذي يتضمّنه سجل خطواتك؟",
             "Your phone and watch record movement while they’re with you. Badan compares days with readings and leaves gaps out of the comparison.",
             "يسجّل هاتفك وساعتك الحركة عندما يكونان معك. يقارن بدن الأيام التي تتوفّر لها قراءات ويستبعد الفجوات من المقارنة.",
             "https://support.apple.com/en-euro/guide/iphone/iphbb8259c61/ios"),
        card("sleep-schedule", .sleep, 5, "Your body follows a clock", "يتّبع جسمك ساعة داخلية",
             "A regular sleep and wake schedule helps keep your body clock in rhythm. A change in your weekend routine can shift when you feel ready to sleep.",
             "يساعد انتظام مواعيد النوم والاستيقاظ على الحفاظ على إيقاع ساعتك الداخلية. وقد يؤدي تغيّر روتين عطلة نهاية الأسبوع إلى تغيّر الوقت الذي تشعر فيه بالنعاس.",
             sleepHabits),
        card("resting-and-active-pulse", .heart, 6, "Pulse changes with what you’re doing", "يتغيّر نبضك مع نشاطك",
             "Apple Watch uses motion alongside background pulse readings to estimate resting heart rate. Compare resting readings with other resting readings.",
             "تستخدم ساعة Apple بيانات الحركة إلى جانب قراءات النبض في الخلفية لتقدير نبض الراحة. قارِن قراءات الراحة بقراءات الراحة الأخرى.",
             "https://support.apple.com/120277"),
        card("distance-estimate", .movement, 7, "How your watch estimates distance", "كيف تقدّر ساعتك المسافة؟",
             "Your watch can learn your stride, which helps estimate distance and pace when GPS is limited. Calibration can improve those estimates.",
             "يمكن لساعتك التعرّف على طول خطوتك، مما يساعدها على تقدير المسافة والوتيرة عند ضعف إشارة GPS. وقد تحسّن المعايرة هذه التقديرات.",
             "https://support.apple.com/105048"),
        card("sleep-stages", .sleep, 8, "Your watch estimates sleep stages", "تقدّر ساعتك مراحل النوم",
             "A supported watch estimates when you were awake and when you were in each sleep stage. Stage charts are most useful as a record of trends across nights.",
             "تقدّر الساعة المدعومة أوقات اليقظة ومراحل النوم. تفيد مخططات المراحل في متابعة الاتجاهات عبر عدة ليالٍ.",
             sleep),
        card("hrv", .heart, 9, "What heart rate variability measures", "ماذا يقيس تباين نبض القلب؟",
             "Heart rate variability describes how much the time between individual beats varies. Apple Health’s SDNN measurement expresses that variation in milliseconds.",
             "يصف تباين نبض القلب مقدار تغيّر الفاصل الزمني بين الضربات. ويعبّر تطبيق «صحتي» عن هذا التباين بالمللي ثانية باستخدام مقياس SDNN.",
             "https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/heartratevariabilitysdnn"),
        card("watch-sensor-gaps", .heart, 10, "Why a pulse reading can be missing", "لماذا قد تغيب قراءة النبض؟",
             "Motion, a loose fit, and changes in blood flow at the wrist can affect what a watch records. Treat a blank period as a gap in your history.",
             "قد تؤثر الحركة وارتخاء الساعة وتغيّرات تدفّق الدم عند المعصم في ما تسجّله الساعة. تعامل مع الفترة الفارغة على أنها فجوة في السجل.",
             "https://support.apple.com/105002"),
        card("light-and-sleep", .sleep, 11, "Light is a cue for your body clock", "يمنح الضوء ساعتك الداخلية إشارة توقيت",
             "Bright evening light can signal wakefulness. If you’re looking at a later sleep pattern, the hour before bed is one part of your routine worth noticing.",
             "قد يشير ضوء المساء الساطع إلى أن وقت اليقظة لا يزال مستمرًا. إذا لاحظت تأخّر نومك، فانظر إلى روتين الساعة التي تسبق النوم.",
             sleepHabits),
        card("overnight-context", .breathing, 12, "Travel can change overnight readings", "قد يغيّر السفر القراءات الليلية",
             "Elevation can affect overnight vital readings. Compare a few nights measured at similar elevations to see how your readings vary in that setting.",
             "قد يؤثر الارتفاع في القراءات الحيوية الليلية. قارِن عدة ليالٍ قِيست على ارتفاعات متشابهة لفهم تغيّر قراءاتك في تلك الظروف.",
             vitals)
    ]

    private static let sleep = "https://support.apple.com/guide/watch/track-your-sleep-crpxel1lvun9/watchos"
    private static let vitals = "https://support.apple.com/120142"
    private static let sleepHabits = "https://www.nhlbi.nih.gov/health/sleep-deprivation/healthy-sleep-habits"

    private static func card(_ id: String, _ topic: KnowledgeTopic, _ rank: Int,
                             _ titleEN: String, _ titleAR: String, _ summaryEN: String, _ summaryAR: String,
                             _ source: String) -> KnowledgeCard {
        KnowledgeCard(id: "education." + id, topic: topic, rank: rank,
                      title: .init(en: titleEN, ar: titleAR), summary: .init(en: summaryEN, ar: summaryAR),
                      sourceURL: URL(string: source))
    }
}
