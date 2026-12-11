import SwiftUI

struct LocalHealthChatScreen: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var composing: Bool
    let cards: [KnowledgeCard]

    @State private var draft = ""
    @State private var turns: [Turn] = []
    @State private var pending: Pending?
    @State private var routeTask: Task<Void, Never>?
    @State private var modelAvailable = false
    @State private var useAppleIntelligence = true

    private struct Turn: Identifiable {
        let id: UUID = UUID()
        let question: String
        let answer: LocalHealthChat.Answer
    }

    private struct Pending: Identifiable {
        let id: UUID = UUID()
        let question: String
    }

    private struct PrivacyKey: Equatable {
        let sample: Bool
        let sensitive: Bool
        let cycle: Bool
        let hiddenMetrics: [String]
        let visibleCards: [String]
        let language: AppLanguage
        let generation: Int
    }

    private var privacyKey: PrivacyKey {
        PrivacyKey(sample: SeedController.isDemoDataActive, sensitive: env.profile.sensitiveModulesEnabled,
                   cycle: env.profile.cycleModuleEnabled, hiddenMetrics: env.profile.hiddenMetricIds.sorted(),
                   visibleCards: cards.map(\.id).sorted(), language: env.language, generation: env.dataGeneration)
    }
    private var sampleData: Bool { SeedController.isDemoDataActive }
    private var topics: [KnowledgeTopic] { LocalHealthChat.topics(in: cards) }
    private var hasSleepPulseComparison: Bool {
        if case .connected? = LocalHealthChat.knownAnswer(to: env.s(LocalHealthChatCopy.sleepPulsePrompt),
                                                         cards: cards, previousID: nil) {
            return true
        }
        return false
    }
    private var isFull: Bool { turns.count >= LocalHealthChat.turnLimit }
    private var canSend: Bool {
        pending == nil && !isFull && !LocalHealthChat.trimmedQuestion(draft).isEmpty
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: BadanSpace.space4) {
                    introduction
                    ForEach(turns) { turn in
                        questionBubble(turn.question)
                        answerBubble(turn.answer).id(turn.id)
                    }
                    if let pending {
                        questionBubble(pending.question)
                        HStack(spacing: BadanSpace.space2) {
                            ProgressView()
                            Text(env.s(LocalHealthChatCopy.finding)).font(BadanFont.caption)
                        }
                        .id(pending.id)
                    }
                    if isFull {
                        BadanCard {
                            VStack(alignment: .leading, spacing: BadanSpace.space2) {
                                Text(env.s(LocalHealthChatCopy.chatLimit)).font(BadanFont.body)
                                Button(env.s(LocalHealthChatCopy.newChat), action: resetChat)
                                    .font(BadanFont.link)
                                    .frame(minHeight: BadanSpace.touchMin)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(BadanSpace.space4)
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: turns.count) { _, _ in
                if let last = turns.last { scroll(to: last.id, reader: reader) }
            }
            .onChange(of: pending?.id) { _, id in
                if let id { scroll(to: id, reader: reader) }
            }
        }
        .background(BadanColor.background)
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .navigationTitle(env.s(LocalHealthChatCopy.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(env.s(KnowledgeDeckCopy.done)) { dismiss() }
                    .accessibilityIdentifier("localHealthChat.done")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if modelAvailable {
                        Toggle(env.s(LocalHealthChatCopy.useAppleIntelligence), isOn: $useAppleIntelligence)
                    }
                    Button(env.s(LocalHealthChatCopy.newChat), systemImage: "square.and.pencil", action: resetChat)
                        .disabled(turns.isEmpty && draft.isEmpty && pending == nil)
                } label: {
                    Label(env.s(LocalHealthChatCopy.settings), systemImage: "ellipsis.circle")
                }
            }
        }
        .task { updateAvailability() }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .active { updateAvailability() }
        }
        .onChange(of: privacyKey) { _, _ in
            resetChat()
            updateAvailability()
        }
        .onDisappear { cancelRequest() }
    }

    private var introduction: some View {
        BadanCard {
            VStack(alignment: .leading, spacing: BadanSpace.space3) {
                Label {
                    Text(env.s(LocalHealthChatCopy.onDevice)).font(BadanFont.sectionTitle)
                } icon: {
                    Image(systemName: "lock.shield").foregroundStyle(BadanColor.primary)
                }
                .accessibilityAddTraits(.isHeader)
                Text(env.s(LocalHealthChatCopy.purpose)).font(BadanFont.body)
                Text(env.s(LocalHealthChatCopy.sessionOnly))
                    .font(BadanFont.caption)
                    .foregroundStyle(BadanColor.textSecondary)
                if sampleData {
                    Text(env.s(KnowledgeDeckCopy.sample))
                        .font(BadanFont.caption.weight(.semibold))
                        .foregroundStyle(BadanColor.textSecondary)
                }
                Text(env.s(modelAvailable && useAppleIntelligence
                    ? LocalHealthChatCopy.modelMode : LocalHealthChatCopy.localMode))
                    .font(BadanFont.caption)
                    .foregroundStyle(BadanColor.textSecondary)
                    .accessibilityIdentifier("localHealthChat.mode")
                if turns.isEmpty && pending == nil {
                    if topics.isEmpty {
                        Text(env.s(LocalHealthChatCopy.emptyCards))
                            .font(BadanFont.caption)
                            .foregroundStyle(BadanColor.textSecondary)
                    }
                    let showComparison = hasSleepPulseComparison
                    if showComparison {
                        Button {
                            send(env.s(LocalHealthChatCopy.sleepPulsePrompt))
                        } label: {
                            Label(env.s(LocalHealthChatCopy.sleepPulsePrompt), systemImage: "chart.xyaxis.line")
                                .font(BadanFont.bodyCompact.weight(.medium))
                                .frame(minHeight: BadanSpace.touchMin, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(BadanColor.primary)
                        .accessibilityIdentifier("localHealthChat.prompt.compare")
                    }
                    ForEach(Array(topics.prefix(showComparison ? 3 : 4))) { topic in
                        Button {
                            send(env.s(LocalHealthChat.prompt(for: topic)))
                        } label: {
                            Label(env.s(LocalHealthChat.prompt(for: topic)), systemImage: topic.deckIcon)
                                .font(BadanFont.bodyCompact.weight(.medium))
                                .frame(minHeight: BadanSpace.touchMin, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(BadanColor.primary)
                        .accessibilityIdentifier("localHealthChat.prompt." + topic.id)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: BadanSpace.space3) {
            TextField(env.s(LocalHealthChatCopy.placeholder), text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .font(BadanFont.body)
                .padding(BadanSpace.space3)
                .background(BadanColor.surfaceElevated, in: RoundedRectangle(cornerRadius: BadanRadius.control))
                .focused($composing)
                .disabled(isFull)
                .onChange(of: draft) { _, input in
                    if input.count > LocalHealthChat.questionLimit {
                        draft = String(input.prefix(LocalHealthChat.questionLimit))
                    }
                }
                .accessibilityIdentifier("localHealthChat.question")
            Button {
                send(draft)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BadanColor.onPrimary)
                    .frame(width: BadanSpace.touchMin, height: BadanSpace.touchMin)
                    .background(canSend ? BadanColor.primary : BadanColor.textSecondary, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel(env.s(LocalHealthChatCopy.send))
            .accessibilityIdentifier("localHealthChat.send")
        }
        .padding(.horizontal, BadanSpace.space4)
        .padding(.vertical, BadanSpace.space2)
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .background(BadanColor.surface)
    }

    private func questionBubble(_ question: String) -> some View {
        Text(question)
            .font(BadanFont.body)
            .foregroundStyle(BadanColor.textPrimary)
            .padding(BadanSpace.space3)
            .background(BadanColor.surfaceElevated, in: RoundedRectangle(cornerRadius: BadanRadius.control))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel(env.s(LocalHealthChatCopy.you) + ". " + question)
    }

    private func answerBubble(_ answer: LocalHealthChat.Answer) -> some View {
        BadanCard {
            VStack(alignment: .leading, spacing: BadanSpace.space3) {
                Text(env.s(LocalHealthChatCopy.badan))
                    .font(BadanFont.caption.weight(.semibold))
                    .foregroundStyle(BadanColor.primary)
                switch answer {
                case .card(let id, let section):
                    if let card = cards.first(where: { $0.id == id }) {
                        cardAnswer(card, section: section)
                    } else {
                        Text(env.s(LocalHealthChatCopy.cardUnavailable)).font(BadanFont.body)
                    }
                case .connected(let primaryID, let relatedID, let section):
                    if let comparison = LocalHealthChat.sharedComparison(primaryID: primaryID, relatedID: relatedID,
                                                                         cards: cards) {
                        KnowledgeSharedComparisonView(comparison: comparison, showDates: section == .evidence,
                                                      primaryCardID: primaryID, relatedCardID: relatedID)
                    } else {
                        Text(env.s(LocalHealthChatCopy.noSharedComparison)).font(BadanFont.body)
                    }
                case .noComparison(let topic):
                    Text(env.s(LocalHealthChatCopy.noComparison.filling(["topic": env.s(topic.title)])))
                        .font(BadanFont.body)
                case .noMeasurement(let measurement):
                    Text(env.s(LocalHealthChatCopy.noMeasurement.filling(["measurement": env.s(measurement)])))
                        .font(BadanFont.body)
                case .noSharedComparison:
                    Text(env.s(LocalHealthChatCopy.noSharedComparison)).font(BadanFont.body)
                case .chooseTwoTopics:
                    Text(env.s(LocalHealthChatCopy.chooseTwoTopics)).font(BadanFont.body)
                case .needsTopic:
                    Text(env.s(LocalHealthChatCopy.needsTopic)).font(BadanFont.body)
                case .care:
                    Text(env.s(LocalHealthChatCopy.care)).font(BadanFont.body)
                case .urgent:
                    Text(env.s(LocalHealthChatCopy.urgent)).font(BadanFont.body)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("localHealthChat.reply")
    }

    @ViewBuilder private func cardAnswer(_ card: KnowledgeCard, section: LocalHealthChat.Section) -> some View {
        Text(env.s(card.title))
            .font(BadanFont.sectionTitle)
            .accessibilityAddTraits(.isHeader)
        if card.evidence == nil {
            Text(env.s(KnowledgeDeckCopy.about))
                .font(BadanFont.caption.weight(.medium))
                .foregroundStyle(BadanColor.textSecondary)
        }
        Text(env.s(card.summary)).font(BadanFont.body)

        if section == .evidence, let evidence = card.evidence {
            evidenceGroup(evidence.current, evidence: evidence)
            evidenceGroup(evidence.comparison, evidence: evidence)
            Text(env.s(evidence.source) + " · " + env.s(evidence.confidence.title))
                .font(BadanFont.caption)
                .foregroundStyle(BadanColor.textSecondary)
        } else if let context = card.bodyContext {
            Text(env.s(context.hypothesis ?? context.meaning)).font(BadanFont.bodyCompact)
            if section == .meaning {
                ForEach(context.companions, id: \.signalName) { companion in
                    Text(env.s(companion.observation)).font(BadanFont.bodyCompact)
                }
                Text(env.s(context.followUp)).font(BadanFont.bodyCompact)
            }
        }
        if card.evidence != nil {
            NavigationLink(value: KnowledgeEvidenceRoute(cardID: card.id)) {
                Label(env.s(KnowledgeDeckCopy.more), systemImage: "chart.xyaxis.line")
                    .font(BadanFont.link)
                    .frame(minHeight: BadanSpace.touchMin, alignment: .leading)
            }
            .foregroundStyle(BadanColor.primary)
            .accessibilityIdentifier("localHealthChat.evidence")
        } else if let url = card.sourceURL {
            Link(env.s(KnowledgeDeckCopy.readSource), destination: url)
                .font(BadanFont.link)
                .frame(minHeight: BadanSpace.touchMin, alignment: .leading)
        }
    }

    private func evidenceGroup(_ group: KnowledgeGroup, evidence: KnowledgeEvidence) -> some View {
        VStack(alignment: .leading, spacing: BadanSpace.space1) {
            Text(env.s(group.label)).font(BadanFont.bodyCompact.weight(.semibold))
            if let median = group.median {
                Text(env.format.number(median, fraction: 1) + " " + env.s(evidence.unit) + " · "
                    + env.s(LocalHealthChatCopy.readings.filling(["count": env.format.number(Double(group.points.count))])))
                    .font(BadanFont.caption)
            }
            if let first = group.points.first, let last = group.points.last {
                let formatter = dateFormatter(zone: evidence.timeZoneID)
                Text(formatter.string(from: first.date) + " – " + formatter.string(from: last.date))
                    .font(BadanFont.caption)
            }
        }
        .foregroundStyle(BadanColor.textSecondary)
    }

    private func dateFormatter(zone: String?) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = env.language.locale
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone.flatMap(TimeZone.init(identifier:)) ?? .current
        formatter.dateStyle = .medium
        return formatter
    }

    private func scroll(to id: UUID, reader: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : BadanMotion.easeInOut(BadanMotion.standard, reduceMotion: false)) {
            reader.scrollTo(id, anchor: .bottom)
        }
    }

    private func updateAvailability() {
        modelAvailable = LocalHealthChatModel.isAvailable(for: env.language)
    }

    private func send(_ input: String) {
        let question = LocalHealthChat.trimmedQuestion(input)
        guard !question.isEmpty, pending == nil, !isFull else { return }
        draft = ""
        composing = false
        let previousAnswer = turns.last?.answer
        if let answer = LocalHealthChat.knownAnswer(to: question, cards: cards, previousID: previousAnswer?.cardID,
                                                    previousRelatedID: previousAnswer?.relatedCardID) {
            turns.append(Turn(question: question, answer: answer))
            return
        }
        guard modelAvailable, useAppleIntelligence, !topics.isEmpty else {
            turns.append(Turn(question: question, answer: .needsTopic))
            return
        }
        let request = Pending(question: question)
        let allowed = topics
        let language = env.language
        pending = request
        routeTask = Task { @MainActor in
            let route = await LocalHealthChatModel.route(question: question, allowedTopics: allowed, language: language)
            guard !Task.isCancelled, pending?.id == request.id else { return }
            let answer = LocalHealthChat.modelAnswer(route, question: question, cards: cards)
            turns.append(Turn(question: question, answer: answer))
            pending = nil
            routeTask = nil
        }
    }

    private func cancelRequest() {
        routeTask?.cancel()
        routeTask = nil
        pending = nil
    }

    private func resetChat() {
        cancelRequest()
        turns.removeAll()
        draft = ""
    }
}

enum LocalHealthChatCopy {
    static let title = LocalizedString(en: "Ask Badan", ar: "اسأل بدن")
    static let onDevice = LocalizedString(en: "On this device", ar: "على هذا الجهاز")
    static let purpose = LocalizedString(en: "Ask what changed in your records, what it may mean, or which readings support a card.",
                                         ar: "اسأل عمّا تغيّر في سجلك، أو ما قد يعنيه التغيّر، أو القراءات التي تستند إليها البطاقة.")
    static let sessionOnly = LocalizedString(en: "This chat stays on your device and clears when you close it.",
                                             ar: "تبقى المحادثة على جهازك وتُمسح عند إغلاقها.")
    static let modelMode = LocalizedString(en: "Apple Intelligence can match your wording to a topic. Replies come from your available cards.",
                                           ar: "يمكن لذكاء آبل مطابقة صياغة سؤالك مع موضوع. تأتي الإجابات من بطاقاتك المتاحة.")
    static let localMode = LocalizedString(en: "Local topic matching is active. Try mentioning sleep, pulse, or a topic from your cards.",
                                           ar: "مطابقة المواضيع المحلية مفعّلة. جرّب ذكر النوم أو النبض أو موضوع من بطاقاتك.")
    static let useAppleIntelligence = LocalizedString(en: "Match topics with Apple Intelligence", ar: "مطابقة المواضيع بذكاء آبل")
    static let finding = LocalizedString(en: "Finding a matching card…", ar: "جارٍ البحث عن بطاقة مناسبة…")
    static let placeholder = LocalizedString(en: "Ask about your records", ar: "اسأل عن سجلك")
    static let send = LocalizedString(en: "Send question", ar: "إرسال السؤال")
    static let you = LocalizedString(en: "You", ar: "أنت")
    static let badan = LocalizedString(en: "Badan", ar: "بدن")
    static let settings = LocalizedString(en: "Chat options", ar: "خيارات المحادثة")
    static let newChat = LocalizedString(en: "Clear chat", ar: "مسح المحادثة")
    static let chatLimit = LocalizedString(en: "You’ve reached the end of this chat. Clear it to start a new one.",
                                           ar: "وصلت إلى نهاية هذه المحادثة. امسحها لبدء محادثة جديدة.")
    static let emptyCards = LocalizedString(en: "Cards available in Explore can be discussed here.",
                                             ar: "يمكنك مناقشة البطاقات المتاحة في «استكشف» هنا.")
    static let sleepPulsePrompt = LocalizedString(en: "Compare my sleep and pulse", ar: "قارن النوم مع النبض")
    static let noSharedComparison = LocalizedString(en: "There aren’t enough shared dates to compare these readings. You can ask about either topic separately.",
                                                     ar: "لا توجد تواريخ مشتركة كافية لمقارنة هذه القراءات. يمكنك السؤال عن أيٍّ من الموضوعين على حدة.")
    static let chooseTwoTopics = LocalizedString(en: "Choose two topics to compare on the same dates.",
                                                 ar: "اختر موضوعين للمقارنة في التواريخ نفسها.")
    static let noComparison = LocalizedString(en: "You currently have no available card for {topic}. Ask about another topic in your deck.",
                                               ar: "لا تتوفر حاليًا بطاقة عن {topic}. اسأل عن موضوع آخر في بطاقاتك.")
    static let noMeasurement = LocalizedString(en: "There’s no recorded comparison for {measurement} in your current cards.",
                                                ar: "لا توجد مقارنة مسجّلة لـ{measurement} في بطاقاتك الحالية.")
    static let needsTopic = LocalizedString(en: "Try naming a topic from your cards, such as sleep or pulse. I can explain a finding and show the readings it uses.",
                                             ar: "جرّب ذكر موضوع من بطاقاتك، مثل النوم أو النبض. يمكنني شرح الملاحظة وعرض القراءات التي تستند إليها.")
    static let cardUnavailable = LocalizedString(en: "This card is no longer available in your current deck.",
                                                   ar: "لم تعد هذه البطاقة متاحة في بطاقاتك الحالية.")
    static let care = LocalizedString(en: "A clinician or pharmacist can help with diagnosis, treatment, and medication decisions. If you’d like to review a recorded pattern, ask about a topic in your cards.",
                                       ar: "يمكن لطبيب أو صيدلي مساعدتك في التشخيص والعلاج وقرارات الأدوية. يمكنك سؤالي عن نمط مسجّل في أحد مواضيع بطاقاتك.")
    static let urgent = LocalizedString(en: "If this is happening now or you may be in immediate danger, contact local emergency services now.",
                                         ar: "إذا كان هذا يحدث الآن أو كنت في خطر مباشر، فاتصل بخدمات الطوارئ المحلية فورًا.")
    static let readings = LocalizedString(en: "{count} readings", ar: "{count} قراءة")
}
