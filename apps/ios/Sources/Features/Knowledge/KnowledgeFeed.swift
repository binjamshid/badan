import Foundation

/// Read only. Opening the deck neither prompts for new Health access nor writes health history.
@MainActor
enum KnowledgeFeed {
    static func load(_ env: AppEnvironment, topics: Set<KnowledgeTopic>,
                     hiddenTopics: Set<KnowledgeTopic> = []) -> [KnowledgeCard] {
        let tailored = env.profile.sensitiveModulesEnabled
            ? (try? TailoredKnowledgeCards.load(env, topics: topics)) ?? [] : []
        let eligibleTailored = tailored.filter { topics.contains($0.topic) }
        let comparisons = (try? GeneralKnowledgeCards.load(
            env, tailored: eligibleTailored,
            includeFatigue: env.profile.sensitiveModulesEnabled && topics.contains(.symptoms),
            hiddenTopics: hiddenTopics
        )) ?? KnowledgeBodyInterpretation.apply(to: eligibleTailored, hiddenTopics: hiddenTopics)
        return ranked(comparisons + education.filter { $0.isVisible(hiding: hiddenTopics) })
    }

    static func ranked(_ cards: [KnowledgeCard]) -> [KnowledgeCard] {
        cards.sorted { first, second in
            let firstKey = priority(first)
            let secondKey = priority(second)
            return firstKey == secondKey ? first.id < second.id : firstKey < secondKey
        }
    }

    private static func priority(_ card: KnowledgeCard) -> Int {
        guard let evidence = card.evidence else { return 300 + card.rank }
        // Topically relevant personal findings and repeatable comparisons earn a modest boost.
        let relatedChange = card.bodyContext?.companion?.evidence.confidence == .strong ? 2 : 0
        return card.rank - (card.topic.isTailored ? 3 : 0) - (evidence.confidence == .strong ? 4 : 0) - relatedChange
    }

    private static var education: [KnowledgeCard] {
        let overnight = URL(string: "https://support.apple.com/120142")
        let sleep = URL(string: "https://support.apple.com/guide/watch/track-your-sleep-crpxel1lvun9/watchos")
        let movement = URL(string: "https://support.apple.com/en-euro/guide/iphone/iphbb8259c61/ios")
        return [
            KnowledgeCard(id: "education.sleep-duration", topic: .sleep, rank: 1,
                          title: .init(en: "Why a night got shorter", ar: "لماذا قصرت مدة نومك؟"),
                          summary: .init(en: "A shorter night can come from falling asleep later, waking earlier, or spending more time awake in between. Badan compares each part when there’s enough history.",
                                         ar: "قد تقصر مدة النوم بسبب تأخّر بدايته أو الاستيقاظ مبكرًا أو قضاء وقت أطول مستيقظًا خلال الليل. يقارن بدن كل جزء عندما تتوفّر بيانات كافية."),
                          sourceURL: sleep),
            KnowledgeCard(id: "education.overnight-pulse", topic: .heart, rank: 2,
                          title: .init(en: "Start with your usual range", ar: "ابدأ بنطاقك المعتاد"),
                          summary: .init(en: "Overnight pulse can vary with exercise, sleep, travel, alcohol, and illness. Several nights measured the same way give you more context than one reading.",
                                         ar: "قد يتغيّر نبضك الليلي مع التمرين والنوم والسفر والكحول والمرض. تمنحك عدة ليالٍ قِيست بالطريقة نفسها سياقًا أوسع من قراءة واحدة."),
                          sourceURL: overnight),
            KnowledgeCard(id: "education.breathing", topic: .breathing, rank: 3,
                          title: .init(en: "Breaths per minute while you sleep", ar: "عدد الأنفاس في الدقيقة أثناء النوم"),
                          summary: .init(en: "Sleeping breathing rate is based on the periods your watch recorded. A comparison is more meaningful when both periods include enough nights with readings.",
                                         ar: "يعتمد معدل التنفس أثناء النوم على الفترات التي سجّلتها ساعتك. تكون المقارنة أوضح عندما تتوفّر قراءات لعدد كافٍ من الليالي في الفترتين."),
                          sourceURL: sleep),
            KnowledgeCard(id: "education.movement", topic: .movement, rank: 4,
                          title: .init(en: "What your step history includes", ar: "ما الذي يتضمّنه سجل خطواتك؟"),
                          summary: .init(en: "Your phone and watch record steps while they’re with you. Badan compares days with readings and leaves gaps out of the comparison.",
                                         ar: "يسجّل هاتفك وساعتك خطواتك عندما يكونان معك. يقارن بدن الأيام التي تتوفّر لها قراءات ويستبعد الفجوات من المقارنة."),
                          sourceURL: movement)
        ]
    }
}
