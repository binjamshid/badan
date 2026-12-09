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
    @State private var preferences: KnowledgeDeckPreferences?
    @State private var cards: [KnowledgeCard] = []
    @State private var reviewed: Set<String> = []
    @State private var lastReview: Review?
    @State private var mode = Mode.explore
    @State private var presentedSheet: PresentedSheet?
    @State private var didLoad = false
    @State private var preferencesError = false
    @State private var departingEdge: Edge = .leading
    @GestureState private var dragX: CGFloat = 0

    private enum Mode: Hashable { case explore, saved }

    private enum PresentedSheet: Identifiable {
        case topics
        case history(String)

        var id: String {
            switch self {
            case .topics: "topics"
            case .history(let id): "card-" + id
            }
        }
    }

    private struct Review {
        let id: String
        let previousSaved: [String]?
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
            !hidden.contains(card.topic) && (!card.topic.isTailored || enabledTopics.contains(card.topic))
        }
    }
    private var reviewableCards: [KnowledgeCard] {
        let savedIDs = Set(preferences?.savedCardIDs ?? [])
        return filteredCards.filter { !savedIDs.contains($0.id) }
    }
    private var nextCards: [KnowledgeCard] { reviewableCards.filter { !reviewed.contains($0.id) } }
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
            ToolbarItem(placement: .primaryAction) {
                Button {
                    presentedSheet = .topics
                } label: {
                    Label(env.s(KnowledgeDeckCopy.topics), systemImage: "slider.horizontal.3")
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
                }
            }
            .tint(BadanColor.primary)
        }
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
                           actionTitle: env.s(KnowledgeDeckCopy.topics)) { presentedSheet = .topics }
        } else {
            EmptyStateView(icon: "checkmark.circle", title: env.s(KnowledgeDeckCopy.allReviewedTitle),
                           message: env.s(KnowledgeDeckCopy.allReviewedMessage),
                           actionTitle: reviewableCards.isEmpty ? nil : env.s(KnowledgeDeckCopy.restart)) {
                reviewed.removeAll()
                lastReview = nil
            }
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

    private func topicToggle(_ topic: KnowledgeTopic, enabled: Bool) -> some View {
        Toggle(isOn: Binding(get: { enabled }, set: { setTopic(topic, enabled: $0) })) {
            Label(env.s(topic.title), systemImage: topic.deckIcon)
        }
        .disabled(preferences == nil)
        .tint(BadanColor.primary)
        .accessibilityIdentifier("knowledgeDeck.topic." + topic.id)
    }

    private var preferenceNotice: some View {
        Text(env.s(preferencesError ? KnowledgeDeckCopy.preferencesFailed : KnowledgeDeckCopy.preferencesUnavailable))
            .font(BadanFont.caption)
            .foregroundStyle(BadanColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load() {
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
        let priorSaved = preferences?.savedCardIDs
        departingEdge = save == (layoutDirection == .leftToRight) ? .trailing : .leading
        withAnimation(motion) {
            if save {
                guard var next = preferences else { return }
                next.save(card.id)
                guard update(next) else { return }
            }
            reviewed.insert(card.id)
            lastReview = Review(id: card.id, previousSaved: save ? priorSaved : nil)
        }
    }

    private func undo() {
        guard let lastReview else { return }
        withAnimation(motion) {
            if let previousSaved = lastReview.previousSaved {
                guard var next = preferences else { return }
                next.savedCardIDs = previousSaved
                guard update(next) else { return }
            }
            reviewed.remove(lastReview.id)
            self.lastReview = nil
        }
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
