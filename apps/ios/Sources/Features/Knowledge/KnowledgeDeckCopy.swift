import Foundation

enum KnowledgeDeckCopy {
    static let title = LocalizedString(en: "Did you know?", ar: "هل تعلم؟")
    static let detailedView = LocalizedString(en: "Detailed view", ar: "عرض تفصيلي")
    static let detailedInsights = LocalizedString(en: "Detailed insights", ar: "ملاحظات تفصيلية")
    static let relatedFindings = LocalizedString(en: "Related findings", ar: "ملاحظات مرتبطة")
    static let compareSharedReadings = LocalizedString(en: "Compare shared readings", ar: "قارن القراءات المشتركة")
    static let onSharedDates = LocalizedString(en: "Typical readings on shared dates", ar: "القراءات المعتادة في التواريخ المشتركة")
    static let dateGroupCounts = LocalizedString(en: "{comparison} comparison dates · {current} current dates",
                                                 ar: "{comparison} تاريخًا للمقارنة · {current} تاريخًا للمجموعة الحالية")
    static let sharedCalendarDates = LocalizedString(en: "See shared dates", ar: "اعرض التواريخ المشتركة")
    static let comparisonDates = LocalizedString(en: "Comparison dates", ar: "تواريخ المقارنة")
    static let currentDates = LocalizedString(en: "Current dates", ar: "تواريخ المجموعة الحالية")
    static let matchedDirectionReversed = LocalizedString(
        en: "This reading moves in a different direction on the shared dates than in its full comparison.",
        ar: "تتغيّر هذه القراءة في اتجاه مختلف في التواريخ المشتركة مقارنةً باتجاهها في المقارنة الكاملة.")
    static let sharedDates = LocalizedString(en: "{count} shared dates across both groups",
                                             ar: "{count} تاريخًا مشتركًا عبر المجموعتين")
    static let explore = LocalizedString(en: "Explore", ar: "استكشف")
    static let saved = LocalizedString(en: "Saved", ar: "المحفوظة")
    static let topics = LocalizedString(en: "Topics", ar: "المواضيع")
    static let topicsAndInterests = LocalizedString(en: "Topics and interests", ar: "المواضيع والاهتمامات")
    static let interests = LocalizedString(en: "I’m interested in", ar: "أنا مهتم بـ")
    static let interestSelected = LocalizedString(en: "Selected", ar: "محدّد")
    static let interestAvailable = LocalizedString(en: "Not selected", ar: "غير محدّد")
    static let interestsHelp = LocalizedString(en: "Choose what to see more often. Saves and skips also shape future days on this device.",
                                              ar: "اختر ما تودّ رؤيته أكثر. يساعد الحفظ والتخطّي أيضًا في ترتيب بطاقات الأيام القادمة على هذا الجهاز.")
    static let resetLearning = LocalizedString(en: "Reset learned preferences", ar: "مسح التفضيلات المستفادة")
    static let askBadan = LocalizedString(en: "Ask Badan", ar: "اسأل بدن")
    static let done = LocalizedString(en: "Done", ar: "تم")
    static let skip = LocalizedString(en: "Skip", ar: "تخطَّ")
    static let save = LocalizedString(en: "Save", ar: "احفظ")
    static let undo = LocalizedString(en: "Undo", ar: "تراجع")
    static let unsave = LocalizedString(en: "Remove from Saved", ar: "إزالة من المحفوظة")
    static let showMore = LocalizedString(en: "Show more", ar: "عرض المزيد")
    static let batchComplete = LocalizedString(en: "You’ve finished this set", ar: "انتهت هذه المجموعة")
    static let batchHelp = LocalizedString(en: "Open another set of up to five cards.",
                                           ar: "افتح مجموعة أخرى تصل إلى خمس بطاقات.")
    static let more = LocalizedString(en: "See my history", ar: "اطّلع على سجلي")
    static let bodyMeaning = LocalizedString(en: "What this may mean for you", ar: "ما قد يعنيه هذا لك")
    static let lookFor = LocalizedString(en: "What to look for", ar: "ما يستحق المتابعة")
    static let readHealthContext = LocalizedString(en: "Read about the health context", ar: "اقرأ عن السياق الصحي")
    static let about = LocalizedString(en: "About this measurement", ar: "عن هذا القياس")
    static let history = LocalizedString(en: "From your history", ar: "من سجلك")
    static let sample = LocalizedString(en: "Sample records", ar: "سجلات تجريبية")
    static let swipeStart = LocalizedString(en: "Swipe left to skip · Swipe right to save",
                                            ar: "مرّر إلى اليسار للتخطّي · مرّر إلى اليمين للحفظ")
    static let swipeHint = LocalizedString(en: "Use Skip or Save to move to the next card.",
                                           ar: "استخدم زر التخطي أو الحفظ للانتقال إلى البطاقة التالية.")
    static let allReviewedTitle = LocalizedString(en: "You’re caught up", ar: "اطّلعت على جميع البطاقات")
    static let allReviewedMessage = LocalizedString(en: "Check back another day or open Saved.",
                                                    ar: "عُد في يوم آخر أو افتح البطاقات المحفوظة.")
    static let emptyTitle = LocalizedString(en: "No cards to show", ar: "لا بطاقات متاحة")
    static let emptyMessage = LocalizedString(en: "Choose which topics appear in your deck.",
                                             ar: "اختر المواضيع التي تريد ظهورها في البطاقات.")
    static let noSavedTitle = LocalizedString(en: "No saved cards to show", ar: "لا بطاقات محفوظة لعرضها")
    static let noSavedMessage = LocalizedString(en: "Save a card from Explore to return to it here.",
                                               ar: "احفظ بطاقة من «استكشف» لتعود إليها هنا.")
    static let savedUnavailable = LocalizedString(en: "Saved card is unavailable", ar: "البطاقة المحفوظة غير متاحة")
    static let savedUnavailableHelp = LocalizedString(en: "Its topic or comparison may become available again when your settings or records change.",
                                                       ar: "قد يعود موضوعها أو مقارنتها عند تغيّر إعداداتك أو سجلاتك.")
    static let generalTitle = LocalizedString(en: "General topics", ar: "مواضيع عامة")
    static let generalHelp = LocalizedString(en: "Choose which measurements appear in Explore and Saved.",
                                            ar: "اختر القياسات التي تظهر في «استكشف» و«المحفوظة».")
    static let tailoredTitle = LocalizedString(en: "Cards from your logs", ar: "بطاقات من سجلاتك")
    static let tailoredHelp = LocalizedString(en: "Turn on each topic you want Badan to compare with your health history. Your choices and saved cards stay on this device.",
                                             ar: "فعّل كل موضوع تريد أن يقارنه بدن بسجلك الصحي. تبقى اختياراتك وبطاقاتك المحفوظة على هذا الجهاز.")
    static let tailoredUnavailable = LocalizedString(en: "Enable Sensitive Records in Settings to use personal logs for cards.",
                                                    ar: "فعّل السجلات الحساسة في الإعدادات لاستخدام سجلاتك الشخصية في البطاقات.")
    static let source = LocalizedString(en: "Source", ar: "المصدر")
    static let medication = LocalizedString(en: "Logged medication", ar: "الدواء المسجّل")
    static let readSource = LocalizedString(en: "Read the source", ar: "اقرأ المصدر")
    static let howCompared = LocalizedString(en: "How Badan compared these records", ar: "كيف قارن بدن هذه السجلات")
    static let observations = LocalizedString(en: "Observations", ar: "المشاهدات")
    static let observationCount = LocalizedString(en: "{count} observations", ar: "عدد المشاهدات: {count}")
    static let median = LocalizedString(en: "Median", ar: "الوسيط")
    static let spread = LocalizedString(en: "Observed range", ar: "النطاق المرصود")
    static let evidence = LocalizedString(en: "Evidence", ar: "الأدلة")
    static let dates = LocalizedString(en: "Dates in the comparison", ar: "تواريخ المقارنة")
    static let consistency = LocalizedString(en: "The direction was consistent across both halves of the comparison.",
                                             ar: "ظهر الاتجاه نفسه في نصفي المقارنة.")
    static let moderate = LocalizedString(en: "The comparison met the minimum data requirement. Its repeatability is still uncertain.",
                                          ar: "استوفت المقارنة الحد الأدنى من البيانات، لكن تكرار النمط لا يزال غير مؤكد.")
    static let association = LocalizedString(en: "This describes a pattern in your records. Other factors can contribute to it.",
                                             ar: "يصف هذا نمطًا في سجلاتك. قد تساهم فيه عوامل أخرى.")
    static let preferencesUnavailable = LocalizedString(en: "Card preferences couldn’t be loaded. You can still browse general cards.",
                                                        ar: "تعذّر تحميل تفضيلات البطاقات. لا يزال بإمكانك تصفّح البطاقات العامة.")
    static let preferencesFailed = LocalizedString(en: "Your choice couldn’t be saved. Try again.",
                                                   ar: "تعذّر حفظ اختيارك. حاول مرة أخرى.")
}

extension KnowledgeTopic {
    var deckIcon: String {
        switch self {
        case .sleep: "moon.zzz"
        case .movement: "figure.walk"
        case .heart: "heart"
        case .breathing: "lungs"
        case .medication: "pills"
        case .symptoms: "waveform.path"
        case .cycle: "calendar"
        case .illness: "cross.case"
        }
    }
}
