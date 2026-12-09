import SwiftUI

struct KnowledgeDeckEntryCard: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        NavigationLink { KnowledgeDeckScreen() } label: {
            BadanCard {
                HStack(spacing: BadanSpace.space3) {
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(BadanColor.primary)
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: BadanSpace.space1) {
                        Text(env.s(KnowledgeDeckCopy.title))
                            .font(BadanFont.bodyCompact.weight(.medium))
                            .foregroundStyle(BadanColor.textPrimary)
                        Text(env.s(KnowledgeDeckCopy.openDescription))
                            .font(BadanFont.caption)
                            .foregroundStyle(BadanColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(BadanFont.caption)
                        .foregroundStyle(BadanColor.textSecondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: BadanSpace.touchMin)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("knowledgeDeck.entry")
    }
}

struct KnowledgeDeckScreen: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var scenePhase
    @State private var preferences: KnowledgeDeckPreferences?
    @State private var cards: [KnowledgeCard] = []
    @State private var reviewed: Set<String> = []
    @State private var lastReview: Review?
    @State private var dayKey = ""
    @State private var rankingDate = Date.distantPast
    @State private var revealed = KnowledgeDeckRanking.pageSize
    @State private var mode = Mode.explore
    @State private var presentedSheet: PresentedSheet?
    @State private var showInterests = false
    @State private var didLoad = false
    @State private var preferencesError = false
    @State private var departingEdge: Edge = .leading
    @GestureState private var dragX: CGFloat = 0

    private enum Mode: Hashable { case explore, saved }

    private enum PresentedSheet: Identifiable {
        case topics
        case history(String)
        case chat

        var id: String {
            switch self {
            case .topics: "topics"
            case .history(let id): "card-" + id
            case .chat: "local-chat"
            }
        }
    }

    private struct Review {
        let id: String
        let previousPreferences: KnowledgeDeckPreferences?
    }

    private struct LoadKey: Hashable {
        let generation: Int
        let sensitive: Bool
        let sample: Bool
        let hiddenMetrics: [String]
        let cycleEnabled: Bool
    }

    private var sample: Bool { SeedController.isDemoDataActive }
    private var preferenceStore: KnowledgeDeckPreferenceStore {
        KnowledgeDeckPreferenceStore(sensitive: env.database.sensitive, sampleData: sample)
    }
    private var enabledTopics: Set<KnowledgeTopic> {
        guard env.profile.sensitiveModulesEnabled else { return [] }
        return preferences?.enabledTopics ?? []
    }
    private var filteredCards: [KnowledgeCard] {
        let hidden = preferences?.hiddenTopics ?? []
        return cards.filter { card in
            card.isVisible(hiding: hidden) && (!card.topic.isTailored || enabledTopics.contains(card.topic))
        }
    }
    private var reviewableCards: [KnowledgeCard] {
        let savedIDs = Set(preferences?.savedCardIDs ?? [])
        return filteredCards.filter { !savedIDs.contains($0.id) }
    }
    private var reviewedToday: Set<String> {
        let persisted = preferences?.reviews.filter { $0.day == dayKey }.map(\.cardID) ?? []
        return reviewed.union(persisted)
    }
    private var remainingCards: [KnowledgeCard] {
        let ranked = KnowledgeDeckRanking.ordered(reviewableCards, preferences: preferences,
                                                   date: rankingDate, timeZone: TimeZone.current.identifier)
        let alreadyReviewed = reviewedToday
        return ranked.filter { !alreadyReviewed.contains($0.id) }
    }
    private var nextCards: [KnowledgeCard] {
        Array(remainingCards.prefix(max(0, revealed - reviewedToday.count)))
    }
    private var savedIDs: [String] { preferences?.savedCardIDs ?? [] }
    private var motion: Animation? { BadanMotion.easeInOut(BadanMotion.standard, reduceMotion: reduceMotion) }

    var body: some View {
        ScrollView {
            VStack(spacing: BadanSpace.space6) {
                Picker(env.s(KnowledgeDeckCopy.title), selection: $mode) {
                    Text(env.s(KnowledgeDeckCopy.explore)).tag(Mode.explore)
                    Text(env.s(KnowledgeDeckCopy.saved)).tag(Mode.saved)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("knowledgeDeck.mode")

                if preferencesError || (didLoad && preferences == nil) {
                    preferenceNotice
                }

                if !didLoad {
                    ProgressView()
                        .tint(BadanColor.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, BadanSpace.space8)
                } else if mode == .saved {
                    savedContent
                } else {
                    exploreContent
                }
            }
            .padding(.horizontal, BadanSpace.space4)
            .padding(.vertical, BadanSpace.space5)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .background(BadanColor.background)
        .navigationTitle(env.s(KnowledgeDeckCopy.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    presentedSheet = .chat
                } label: {
                    Label(env.s(KnowledgeDeckCopy.askBadan), systemImage: "text.bubble")
                }
                .tint(BadanColor.primary)
                .accessibilityIdentifier("knowledgeDeck.askBadan")
                Button {
                    openTopics()
                } label: {
                    Label(env.s(KnowledgeDeckCopy.topicsAndInterests), systemImage: "slider.horizontal.3")
                }
                .tint(BadanColor.primary)
                .accessibilityIdentifier("knowledgeDeck.topics")
            }
        }
        .task(id: LoadKey(generation: env.dataGeneration, sensitive: env.profile.sensitiveModulesEnabled,
                          sample: sample, hiddenMetrics: env.profile.hiddenMetricIds.sorted(),
                          cycleEnabled: env.profile.cycleModuleEnabled)) {
            load()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshDay() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refreshDay() }
        .sheet(item: $presentedSheet) { sheet in
            NavigationStack {
                switch sheet {
                case .topics:
                    topicSettings
                case .history(let id):
                    if let card = filteredCards.first(where: { $0.id == id }) {
                        KnowledgeCardHistoryScreen(card: card, sample: sample)
                    } else {
                        EmptyStateView(icon: "tray", title: env.s(KnowledgeDeckCopy.emptyTitle),
                                       message: env.s(KnowledgeDeckCopy.emptyMessage),
                                       actionTitle: env.s(KnowledgeDeckCopy.done)) { presentedSheet = nil }
                    }
                case .chat:
                    LocalHealthChatScreen(cards: filteredCards)
                }
            }
            .tint(BadanColor.primary)
            .id(sheetIdentity(sheet))
        }
    }

    private func sheetIdentity(_ sheet: PresentedSheet) -> String {
        guard case .chat = sheet else { return sheet.id }
        // Restart the navigation stack as well as the transcript when its source records
        // or privacy scope change. This also dismisses an open evidence snapshot.
        let privacy = env.profile.hiddenMetricIds.sorted().joined(separator: "|")
        let topics = (preferences?.hiddenTopics ?? []).map(\.rawValue).sorted().joined(separator: "|")
        let enabled = enabledTopics.map(\.rawValue).sorted().joined(separator: "|")
        return "\(sheet.id)-\(env.dataGeneration)-\(sample)-\(env.profile.sensitiveModulesEnabled)-\(env.profile.cycleModuleEnabled)-\(privacy)-\(topics)-\(enabled)"
    }

    @ViewBuilder private var exploreContent: some View {
        if let card = nextCards.first {
            VStack(spacing: BadanSpace.space5) {
                deckStack(card)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: BadanSpace.touchGap) { reviewButtons(card) }
                        .environment(\.layoutDirection, .leftToRight)
                    VStack(spacing: BadanSpace.space3) { reviewButtons(card) }
                }
                if lastReview != nil { undoButton }
                Text(env.s(KnowledgeDeckCopy.swipeStart))
                    .font(BadanFont.caption)
                    .foregroundStyle(BadanColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .accessibilityHidden(true)
            }
        } else if filteredCards.isEmpty {
            EmptyStateView(icon: "rectangle.on.rectangle", title: env.s(KnowledgeDeckCopy.emptyTitle),
                           message: env.s(KnowledgeDeckCopy.emptyMessage),
                           actionTitle: env.s(KnowledgeDeckCopy.topics), action: openTopics)
        } else if !remainingCards.isEmpty {
            EmptyStateView(icon: "rectangle.on.rectangle", title: env.s(KnowledgeDeckCopy.batchComplete),
                           message: env.s(KnowledgeDeckCopy.batchHelp))
            actionButton(KnowledgeDeckCopy.showMore, icon: "plus", id: "showMore", prominent: true) {
                withAnimation(motion) {
                    revealed = KnowledgeDeckRanking.nextLimit(revealed: revealed, reviewedToday: reviewedToday.count)
                }
            }
            if lastReview != nil { undoButton }
        } else {
            EmptyStateView(icon: "checkmark.circle", title: env.s(KnowledgeDeckCopy.allReviewedTitle),
                           message: env.s(KnowledgeDeckCopy.allReviewedMessage))
            if lastReview != nil { undoButton }
        }
    }

    private func deckStack(_ card: KnowledgeCard) -> some View {
        let hasNext = nextCards.count > 1
        return ZStack(alignment: .bottom) {
            if hasNext {
                RoundedRectangle(cornerRadius: BadanRadius.card)
                    .fill(BadanColor.surfaceElevated)
                    .overlay(RoundedRectangle(cornerRadius: BadanRadius.card).strokeBorder(BadanColor.separator))
                    .frame(height: BadanRadius.card * 2)
                    .padding(.horizontal, BadanSpace.space4)
                    .accessibilityHidden(true)
            }

            KnowledgeDeckCardView(card: card, sample: sample) { presentedSheet = .history(card.id) }
                .padding(.bottom, hasNext ? BadanSpace.space2 : 0)
                .contentShape(.interaction, RoundedRectangle(cornerRadius: BadanRadius.card))
                .overlay(alignment: .topTrailing) {
                    if !reduceMotion && abs(dragX) >= 64 {
                        let action = dragX > 0 ? KnowledgeDeckCopy.save : KnowledgeDeckCopy.skip
                        Text(env.s(action))
                            .font(BadanFont.chip)
                            .foregroundStyle(BadanColor.onPrimary)
                            .padding(BadanSpace.space2)
                            .background(BadanColor.primary, in: Capsule())
                            .padding(BadanSpace.space3)
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                    }
                }
                .rotationEffect(.degrees(reduceMotion ? 0 : Double(dragX) / 22), anchor: .bottom)
                .offset(x: reduceMotion ? 0 : dragX)
                .simultaneousGesture(swipeGesture(card))
                .accessibilityHint(env.s(KnowledgeDeckCopy.swipeHint))
                .accessibilityAction(named: Text(env.s(KnowledgeDeckCopy.skip))) { review(card, save: false) }
                .accessibilityAction(named: Text(env.s(KnowledgeDeckCopy.save))) { review(card, save: true) }
                .transition(.asymmetric(insertion: .opacity,
                                        removal: .move(edge: departingEdge).combined(with: .opacity)))
                .id(card.id)
        }
        .clipped()
    }

    @ViewBuilder private func reviewButtons(_ card: KnowledgeCard) -> some View {
        actionButton(KnowledgeDeckCopy.skip, icon: "arrow.left", id: "skip") { review(card, save: false) }
        actionButton(KnowledgeDeckCopy.save, icon: "bookmark", id: "save", prominent: true) {
            review(card, save: true)
        }
        .disabled(preferences == nil)
    }

    private func actionButton(
        _ title: LocalizedString, icon: String, id: String, prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(env.s(title), systemImage: icon)
                .font(BadanFont.link)
                .foregroundStyle(prominent ? BadanColor.onPrimary : BadanColor.primary)
                .frame(minWidth: 112, minHeight: BadanSpace.touchMin)
                .padding(.horizontal, BadanSpace.space3)
                .background(prominent ? BadanColor.primary : BadanColor.primary.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: BadanRadius.control))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("knowledgeDeck." + id)
    }

    private var undoButton: some View {
        actionButton(KnowledgeDeckCopy.undo, icon: "arrow.uturn.backward", id: "undo", action: undo)
    }

    private func swipeGesture(_ card: KnowledgeCard) -> some Gesture {
        DragGesture(minimumDistance: 18)
            .updating($dragX) { value, offset, _ in
                let x = value.translation.width
                if abs(x) > abs(value.translation.height) * 1.3 {
                    offset = x
                }
            }
            .onEnded { value in
                let x = value.translation.width
                guard abs(x) > abs(value.translation.height) * 1.3, abs(x) >= 64 else { return }
                review(card, save: x > 0)
            }
    }

    @ViewBuilder private var savedContent: some View {
        if savedIDs.isEmpty {
            EmptyStateView(icon: "bookmark", title: env.s(KnowledgeDeckCopy.noSavedTitle),
                           message: env.s(KnowledgeDeckCopy.noSavedMessage))
        } else {
            LazyVStack(spacing: BadanSpace.space4) {
                ForEach(savedIDs, id: \.self) { id in
                    VStack(alignment: .trailing, spacing: BadanSpace.space2) {
                        if let card = filteredCards.first(where: { $0.id == id }) {
                            KnowledgeDeckCardView(card: card, sample: sample) {
                                presentedSheet = .history(card.id)
                            }
                        } else {
                            BadanCard {
                                VStack(alignment: .leading, spacing: BadanSpace.space2) {
                                    Text(env.s(KnowledgeDeckCopy.savedUnavailable))
                                        .font(BadanFont.sectionTitle)
                                    Text(env.s(KnowledgeDeckCopy.savedUnavailableHelp))
                                        .font(BadanFont.caption)
                                        .foregroundStyle(BadanColor.textSecondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        Button {
                            var next = preferences
                            next?.unsave(id)
                            if let next, update(next) { lastReview = nil }
                        } label: {
                            Label(env.s(KnowledgeDeckCopy.unsave), systemImage: "bookmark.slash")
                                .font(BadanFont.link)
                                .frame(minHeight: BadanSpace.touchMin)
                        }
                        .tint(BadanColor.primary)
                    }
                }
            }
        }
    }

    private var topicSettings: some View {
        Form {
            interestSettings
            Section {
                ForEach(KnowledgeTopic.allCases.filter { !$0.isTailored }) { topic in
                    topicToggle(topic, enabled: !(preferences?.hiddenTopics.contains(topic) ?? false))
                }
            } header: {
                Text(env.s(KnowledgeDeckCopy.generalTitle))
            } footer: {
                Text(env.s(KnowledgeDeckCopy.generalHelp))
            }

            Section {
                if env.profile.sensitiveModulesEnabled {
                    ForEach(KnowledgeTopic.allCases.filter(\.isTailored)) { topic in
                        topicToggle(topic, enabled: enabledTopics.contains(topic))
                    }
                } else {
                    Text(env.s(KnowledgeDeckCopy.tailoredUnavailable))
                }
            } header: {
                Text(env.s(KnowledgeDeckCopy.tailoredTitle))
            } footer: {
                Text(env.s(KnowledgeDeckCopy.tailoredHelp))
            }
            if preferencesError || preferences == nil {
                Section { preferenceNotice }
            }
        }
        .navigationTitle(env.s(KnowledgeDeckCopy.topics))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(env.s(KnowledgeDeckCopy.done)) { presentedSheet = nil }
            }
        }
    }

    private var interestSettings: some View {
        Section {
            Button {
                withAnimation(motion) { showInterests.toggle() }
            } label: {
                HStack {
                    Label(env.s(KnowledgeDeckCopy.interests), systemImage: "star")
                        .foregroundStyle(BadanColor.textPrimary)
                    Spacer()
                    Image(systemName: showInterests ? "chevron.down" : "chevron.forward")
                        .font(BadanFont.caption)
                        .foregroundStyle(BadanColor.textSecondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: BadanSpace.touchMin)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("knowledgeDeck.interests")
            if showInterests {
                let hidden = preferences?.hiddenTopics ?? []
                let available = KnowledgeTopic.allCases.filter { topic in
                    !hidden.contains(topic) && (!topic.isTailored || enabledTopics.contains(topic))
                }
                ForEach(available) { topic in
                    let selected = preferences?.interests.contains(topic) ?? false
                    selectionButton(topic, selected: selected, id: "interest." + topic.id) {
                        setInterest(topic, interested: !selected)
                    }
                }
                if preferences?.reviews.isEmpty == false {
                    Button(env.s(KnowledgeDeckCopy.resetLearning)) {
                        guard var next = preferences else { return }
                        next.resetLearning()
                        if update(next) { lastReview = nil }
                    }
                }
            }
        } footer: {
            Text(env.s(KnowledgeDeckCopy.interestsHelp))
        }
    }

    private func openTopics() {
        showInterests = false
        presentedSheet = .topics
    }

    private func selectionButton(_ topic: KnowledgeTopic, selected: Bool, id: String,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(env.s(topic.title))
                    .foregroundStyle(BadanColor.textPrimary)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(BadanColor.primary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: BadanSpace.touchMin)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(preferences == nil)
        .accessibilityValue(env.s(selected ? KnowledgeDeckCopy.interestSelected : KnowledgeDeckCopy.interestAvailable))
        .accessibilityIdentifier("knowledgeDeck." + id)
    }

    private func topicToggle(_ topic: KnowledgeTopic, enabled: Bool) -> some View {
        selectionButton(topic, selected: enabled, id: "topic." + topic.id) {
            setTopic(topic, enabled: !enabled)
        }
    }

    private var preferenceNotice: some View {
        Text(env.s(preferencesError ? KnowledgeDeckCopy.preferencesFailed : KnowledgeDeckCopy.preferencesUnavailable))
            .font(BadanFont.caption)
            .foregroundStyle(BadanColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load() {
        let now = env.now()
        let today = DayAttribution.localDayKey(now, tz: TimeZone.current.identifier)
        if today != dayKey {
            dayKey = today
            rankingDate = now
            reviewed.removeAll()
            lastReview = nil
            revealed = KnowledgeDeckRanking.pageSize
        }
        // An app-level data reset can purge the preferences database. Always reread on invalidation.
        let previous = preferences
        preferences = try? preferenceStore.load()
        preferencesError = false
        if previous != preferences {
            reviewed.removeAll()
            lastReview = nil
        }
        cards = KnowledgeFeed.load(env, topics: enabledTopics, hiddenTopics: preferences?.hiddenTopics ?? [])
        didLoad = true
    }

    private func refreshDay() {
        if DayAttribution.localDayKey(env.now(), tz: TimeZone.current.identifier) != dayKey {
            load()
        }
    }

    @discardableResult private func update(_ next: KnowledgeDeckPreferences) -> Bool {
        do {
            try preferenceStore.save(next)
            preferences = next
            preferencesError = false
            return true
        } catch {
            preferencesError = true
            return false
        }
    }

    private func review(_ card: KnowledgeCard, save: Bool) {
        guard nextCards.first?.id == card.id else { return }
        let prior = preferences
        departingEdge = save == (layoutDirection == .leftToRight) ? .trailing : .leading
        withAnimation(motion) {
            if var next = preferences {
                if save { next.save(card.id) }
                next.record(card, saved: save, at: env.now(), day: dayKey)
                guard update(next) else { return }
            } else if save {
                return
            }
            reviewed.insert(card.id)
            lastReview = Review(id: card.id, previousPreferences: prior)
        }
    }

    private func undo() {
        guard let lastReview else { return }
        withAnimation(motion) {
            if let previous = lastReview.previousPreferences {
                guard update(previous) else { return }
            }
            reviewed.remove(lastReview.id)
            self.lastReview = nil
        }
    }

    private func setInterest(_ topic: KnowledgeTopic, interested: Bool) {
        guard var next = preferences else { return }
        if interested { next.interests.insert(topic) } else { next.interests.remove(topic) }
        if update(next) { lastReview = nil }
    }

    private func setTopic(_ topic: KnowledgeTopic, enabled: Bool) {
        guard var next = preferences else { return }
        if topic.isTailored {
            if enabled { next.enabledTopics.insert(topic) } else { next.enabledTopics.remove(topic) }
        } else {
            if enabled { next.hiddenTopics.remove(topic) } else { next.hiddenTopics.insert(topic) }
        }
        guard update(next) else { return }
        lastReview = nil
        cards = KnowledgeFeed.load(env, topics: self.enabledTopics, hiddenTopics: next.hiddenTopics)
    }
}
