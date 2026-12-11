import Charts
import SwiftUI

struct KnowledgeDeckCardView: View {
    @Environment(AppEnvironment.self) private var env
    let card: KnowledgeCard
    let sample: Bool
    let showHistory: () -> Void

    var body: some View {
        BadanCard(padding: BadanSpace.space6) {
            VStack(alignment: .leading, spacing: BadanSpace.space5) {
                header
                VStack(alignment: .leading, spacing: BadanSpace.space3) {
                    Text(env.s(card.title))
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(BadanColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(env.s(card.summary))
                        .font(.body)
                        .foregroundStyle(BadanColor.textPrimary)
                }
                .fixedSize(horizontal: false, vertical: true)

                if card.evidence != nil {
                    if let context = card.bodyContext {
                        VStack(alignment: .leading, spacing: BadanSpace.space2) {
                            Text(env.s(KnowledgeDeckCopy.bodyMeaning))
                                .font(BadanFont.chip)
                                .foregroundStyle(BadanColor.primary)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("knowledgeDeck.bodyContext")
                            Text(env.s(context.meaning))
                                .font(BadanFont.bodyCompact)
                                .foregroundStyle(BadanColor.textPrimary)
                            if let specificContext = context.hypothesis ?? context.companion?.observation {
                                Text(env.s(specificContext))
                                    .font(BadanFont.caption)
                                    .foregroundStyle(BadanColor.textSecondary)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(BadanSpace.space4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(BadanColor.surfaceElevated, in: RoundedRectangle(cornerRadius: BadanRadius.control))
                    }

                    Button(action: showHistory) {
                        Label(env.s(KnowledgeDeckCopy.more), systemImage: "chart.xyaxis.line")
                            .font(BadanFont.link)
                            .frame(minHeight: BadanSpace.touchMin)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(BadanColor.primary)
                    .accessibilityIdentifier("knowledgeDeck.history")
                } else if let sourceURL = card.sourceURL {
                    Link(destination: sourceURL) {
                        Label(env.s(KnowledgeDeckCopy.readSource), systemImage: "arrow.up.right.square")
                            .font(BadanFont.link)
                            .frame(minHeight: BadanSpace.touchMin)
                    }
                    .foregroundStyle(BadanColor.primary)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("knowledgeDeck.card." + card.id)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: BadanSpace.space3) {
            Image(systemName: card.topic.deckIcon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(BadanColor.primary)
                .frame(width: 44, height: 44)
                .background(BadanColor.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: BadanRadius.control))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: BadanSpace.space1) {
                Text(env.s(card.topic.title))
                    .font(BadanFont.chip)
                    .foregroundStyle(BadanColor.primary)
                let origin = card.evidence == nil ? KnowledgeDeckCopy.about
                    : (sample ? KnowledgeDeckCopy.sample : KnowledgeDeckCopy.history)
                Text(env.s(origin))
                    .font(BadanFont.caption)
                    .foregroundStyle(BadanColor.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

}

struct KnowledgeCardHistoryScreen: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    let card: KnowledgeCard
    let sample: Bool
    let connections: [KnowledgeConnection]
    let showDone: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BadanSpace.space5) {
                Text(env.s(card.title))
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("knowledgeDeck.evidenceTitle")
                Text(env.s(card.summary))
                    .font(.body)
                if sample {
                    Label(env.s(KnowledgeDeckCopy.sample), systemImage: "testtube.2")
                        .font(BadanFont.caption)
                        .foregroundStyle(BadanColor.textSecondary)
                }
                if let evidence = card.evidence {
                    if let context = card.bodyContext {
                        bodyContext(context)
                    }
                    if !connections.isEmpty {
                        relatedFindings
                    }
                    timeline(evidence)
                    method(evidence)
                }
                if let url = card.sourceURL {
                    Link(env.s(KnowledgeDeckCopy.readSource), destination: url)
                        .font(BadanFont.link)
                        .frame(minHeight: BadanSpace.touchMin)
                }
            }
            .foregroundStyle(BadanColor.textPrimary)
            .padding(BadanSpace.space4)
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(BadanColor.background)
        .navigationTitle(env.s(KnowledgeDeckCopy.evidence))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button(env.s(KnowledgeDeckCopy.done)) { dismiss() }
                        .accessibilityIdentifier("knowledgeDeck.closeHistory")
                }
            }
        }
    }

    private var relatedFindings: some View {
        BadanCard {
            VStack(alignment: .leading, spacing: BadanSpace.space3) {
                Text(env.s(KnowledgeDeckCopy.relatedFindings))
                    .font(BadanFont.sectionTitle)
                    .accessibilityAddTraits(.isHeader)
                ForEach(connections) { connection in
                    NavigationLink(value: KnowledgeEvidenceRoute(cardID: connection.id)) {
                        HStack(spacing: BadanSpace.space3) {
                            Image(systemName: connection.card.topic.deckIcon)
                                .foregroundStyle(BadanColor.primary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: BadanSpace.space1) {
                                Text(env.s(connection.card.title))
                                    .font(BadanFont.link)
                                Text(env.s(KnowledgeDeckCopy.sharedDates.filling([
                                    "count": env.format.integer(connection.sharedDates)
                                ])))
                                .font(BadanFont.caption)
                                .foregroundStyle(BadanColor.textSecondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward")
                                .font(BadanFont.caption)
                                .foregroundStyle(BadanColor.textSecondary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: BadanSpace.touchMin)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("knowledgeDeck.connection." + connection.id)
                    if let matched = connection.matched {
                        DisclosureGroup {
                            KnowledgeSharedComparisonView(comparison: matched, showDates: false)
                                .padding(.top, BadanSpace.space2)
                        } label: {
                            Text(env.s(KnowledgeDeckCopy.compareSharedReadings))
                                .font(BadanFont.bodyCompact)
                                .foregroundStyle(BadanColor.primary)
                                .accessibilityIdentifier("knowledgeDeck.compare." + connection.id)
                        }
                    }
                }
            }
        }
    }

    private func bodyContext(_ context: KnowledgeBodyContext) -> some View {
        BadanCard {
            VStack(alignment: .leading, spacing: BadanSpace.space4) {
                Text(env.s(KnowledgeDeckCopy.bodyMeaning))
                    .font(BadanFont.sectionTitle)
                    .accessibilityAddTraits(.isHeader)
                Text(env.s(context.meaning)).font(BadanFont.body)
                ForEach(Array(context.companions.enumerated()), id: \.element.signalName) { index, companion in
                    let evidence = companion.evidence
                    let format = KnowledgeEvidenceFormat(format: env.format, language: env.language,
                                                         timeZoneID: evidence.timeZoneID)
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: BadanSpace.space3) {
                            group(evidence.current, evidence: evidence, format: format, systemImage: "circle.fill",
                                  tint: BadanColor.primary)
                            Divider()
                            group(evidence.comparison, evidence: evidence, format: format, systemImage: "diamond.fill",
                                  tint: BadanColor.textSecondary)
                            labeledValue(KnowledgeDeckCopy.source, env.s(evidence.source))
                            Text(env.s(evidence.confidence.title)).font(BadanFont.link)
                            Text(env.s(evidence.context)).font(BadanFont.caption)
                        }
                        .padding(.top, BadanSpace.space2)
                    } label: {
                        VStack(alignment: .leading, spacing: BadanSpace.space1) {
                            Text(env.s(companion.signalName).capitalized(with: env.language.locale)).font(BadanFont.link)
                            Text(env.s(companion.observation)).font(BadanFont.bodyCompact)
                        }
                    }
                    .accessibilityIdentifier(index == 0 ? "knowledgeDeck.relatedReading" : "knowledgeDeck.relatedReading.\(index)")
                }
                if let hypothesis = context.hypothesis {
                    Text(env.s(hypothesis)).font(BadanFont.body)
                }
                Text(env.s(KnowledgeDeckCopy.lookFor))
                    .font(BadanFont.link)
                    .accessibilityAddTraits(.isHeader)
                Text(env.s(context.followUp)).font(BadanFont.body)
                if let url = context.sourceURL {
                    Link(env.s(KnowledgeDeckCopy.readHealthContext), destination: url)
                        .font(BadanFont.link)
                        .frame(minHeight: BadanSpace.touchMin)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func timeline(_ evidence: KnowledgeEvidence) -> some View {
        let format = KnowledgeEvidenceFormat(format: env.format, language: env.language, timeZoneID: evidence.timeZoneID)
        let unit = env.s(evidence.unit)
        let values = (evidence.current.points + evidence.comparison.points).map(\.value)
        let minimum = values.min() ?? 0
        let maximum = values.max() ?? 0
        let margin = max(0.5, (maximum - minimum) * 0.12)

        return BadanCard {
            VStack(alignment: .leading, spacing: BadanSpace.space4) {
                Text(env.s(KnowledgeDeckCopy.observations))
                    .font(BadanFont.sectionTitle)
                    .accessibilityAddTraits(.isHeader)
                Chart {
                    ForEach(evidence.current.points, id: \.date) { point in
                        PointMark(x: .value(env.s(KnowledgeDeckCopy.dates), point.date), y: .value(unit, point.value))
                            .symbol(.circle)
                            .foregroundStyle(BadanColor.primary)
                    }
                    ForEach(evidence.comparison.points, id: \.date) { point in
                        PointMark(x: .value(env.s(KnowledgeDeckCopy.dates), point.date), y: .value(unit, point.value))
                            .symbol(.diamond)
                            .foregroundStyle(BadanColor.textSecondary)
                    }
                }
                .chartYScale(domain: (minimum - margin)...(maximum + margin))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { tick in
                        AxisTick()
                        AxisValueLabel {
                            if let date = tick.as(Date.self) {
                                Text(format.date(date, includingYear: false))
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks { tick in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let value = tick.as(Double.self) {
                                Text(env.format.number(value, fraction: 1))
                            }
                        }
                    }
                }
                .frame(height: 150)
                .environment(\.layoutDirection, .leftToRight)
                // Each point is available below as a labeled date and value, including in VoiceOver.
                .accessibilityHidden(true)

                group(evidence.current, evidence: evidence, format: format, systemImage: "circle.fill",
                      tint: BadanColor.primary)
                Divider()
                group(evidence.comparison, evidence: evidence, format: format, systemImage: "diamond.fill",
                      tint: BadanColor.textSecondary)
            }
        }
    }

    private func group(_ group: KnowledgeGroup, evidence: KnowledgeEvidence, format: KnowledgeEvidenceFormat,
                       systemImage: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: BadanSpace.space2) {
            Label(env.s(group.label), systemImage: systemImage)
                .font(BadanFont.body.weight(.medium))
                .foregroundStyle(tint)
                .accessibilityAddTraits(.isHeader)
            Text(format.dates(group))
                .font(BadanFont.caption)
                .foregroundStyle(BadanColor.textSecondary)
            Text(env.s(KnowledgeDeckCopy.observationCount.filling(["count": env.format.integer(group.points.count)])))
                .font(BadanFont.caption)
                .foregroundStyle(BadanColor.textSecondary)
            labeledValue(KnowledgeDeckCopy.median, format.value(group.median, unit: evidence.unit))
            if let first = group.points.map(\.value).min(), let last = group.points.map(\.value).max() {
                labeledValue(KnowledgeDeckCopy.spread, format.range(first, last, unit: evidence.unit))
            }
            DisclosureGroup {
                VStack(alignment: .leading, spacing: BadanSpace.space2) {
                    ForEach(group.points, id: \.date) { point in
                        HStack(alignment: .firstTextBaseline) {
                            Text(format.date(point.date))
                            Spacer(minLength: BadanSpace.space2)
                            Text(format.value(point.value, unit: evidence.unit))
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(BadanFont.caption)
                .foregroundStyle(BadanColor.textSecondary)
                .padding(.vertical, BadanSpace.space2)
            } label: {
                Text(env.s(KnowledgeDeckCopy.dates)).font(BadanFont.link)
            }
        }
    }

    private func method(_ evidence: KnowledgeEvidence) -> some View {
        BadanCard {
            VStack(alignment: .leading, spacing: BadanSpace.space3) {
                Text(env.s(KnowledgeDeckCopy.howCompared))
                    .font(BadanFont.sectionTitle)
                    .accessibilityAddTraits(.isHeader)
                Text(env.s(evidence.context)).font(BadanFont.body)
                if let regimenLabel = evidence.regimenLabel {
                    labeledValue(KnowledgeDeckCopy.medication, regimenLabel)
                }
                labeledValue(KnowledgeDeckCopy.source, env.s(evidence.source))
                Text(env.s(evidence.confidence.title))
                    .font(BadanFont.body.weight(.semibold))
                Text(env.s(evidence.confidence == .strong ? KnowledgeDeckCopy.consistency : KnowledgeDeckCopy.moderate))
                Text(env.s(KnowledgeDeckCopy.association))
            }
            .font(BadanFont.body)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func labeledValue(_ label: LocalizedString, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: BadanSpace.space1) {
            Text(env.s(label))
                .font(BadanFont.caption)
                .foregroundStyle(BadanColor.textSecondary)
            Text(value)
                .font(BadanFont.body)
                .foregroundStyle(BadanColor.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct KnowledgeSharedComparisonView: View {
    @Environment(AppEnvironment.self) private var env
    let comparison: KnowledgeMatchedComparison
    let showDates: Bool
    var primaryCardID: String? = nil
    var relatedCardID: String? = nil

    private var format: KnowledgeEvidenceFormat {
        KnowledgeEvidenceFormat(format: env.format, language: env.language, timeZoneID: comparison.timeZone.identifier)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BadanSpace.space3) {
            Text(env.s(KnowledgeDeckCopy.onSharedDates))
                .font(BadanFont.sectionTitle)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("knowledgeDeck.matchedComparison")
            Text(env.s(KnowledgeDeckCopy.dateGroupCounts.filling([
                "comparison": env.format.integer(comparison.comparisonDates.count),
                "current": env.format.integer(comparison.currentDates.count)
            ])))
            .font(BadanFont.caption)
            .foregroundStyle(BadanColor.textSecondary)
            reading(comparison.primary, cardID: primaryCardID)
            Divider()
            reading(comparison.related, cardID: relatedCardID)
            if showDates {
                dates
            } else {
                DisclosureGroup(env.s(KnowledgeDeckCopy.sharedCalendarDates)) { dates }
                    .font(BadanFont.bodyCompact)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func reading(_ reading: KnowledgeMatchedComparison.Reading, cardID: String?) -> some View {
        VStack(alignment: .leading, spacing: BadanSpace.space2) {
            if let cardID {
                NavigationLink(value: KnowledgeEvidenceRoute(cardID: cardID)) {
                    Label(env.s(reading.title), systemImage: "chart.xyaxis.line")
                        .font(BadanFont.link)
                        .frame(minHeight: BadanSpace.touchMin)
                }
                .foregroundStyle(BadanColor.primary)
            } else {
                Text(env.s(reading.title)).font(BadanFont.link)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: BadanSpace.space4) { values(reading) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: BadanSpace.space2) { values(reading) }
            }
            if reading.directionReversed {
                Text(env.s(KnowledgeDeckCopy.matchedDirectionReversed))
                    .font(BadanFont.caption)
                    .foregroundStyle(BadanColor.textSecondary)
            }
        }
    }

    @ViewBuilder private func values(_ reading: KnowledgeMatchedComparison.Reading) -> some View {
        readingValue(reading.comparisonLabel, value: reading.comparison, unit: reading.unit)
        readingValue(reading.currentLabel, value: reading.current, unit: reading.unit)
    }

    private func readingValue(_ label: LocalizedString, value: Double, unit: LocalizedString) -> some View {
        VStack(alignment: .leading, spacing: BadanSpace.space1) {
            Text(env.s(label))
                .font(BadanFont.caption)
                .foregroundStyle(BadanColor.textSecondary)
            Text(format.value(value, unit: unit))
                .font(BadanFont.bodyCompact.monospacedDigit())
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var dates: some View {
        VStack(alignment: .leading, spacing: BadanSpace.space3) {
            dateGroup(KnowledgeDeckCopy.comparisonDates, dates: comparison.comparisonDates)
            dateGroup(KnowledgeDeckCopy.currentDates, dates: comparison.currentDates)
        }
        .accessibilityIdentifier("knowledgeDeck.matchedDates")
    }

    private func dateGroup(_ title: LocalizedString, dates: [Date]) -> some View {
        VStack(alignment: .leading, spacing: BadanSpace.space1) {
            Text(env.s(title)).font(BadanFont.bodyCompact.weight(.semibold))
            Text(dates.map { format.date($0) }.joined(separator: " · "))
                .font(BadanFont.caption)
                .foregroundStyle(BadanColor.textSecondary)
        }
    }
}

private struct KnowledgeEvidenceFormat {
    let format: ValueFormatter
    let language: AppLanguage
    let timeZoneID: String?

    func value(_ value: Double?, unit: LocalizedString) -> String {
        guard let value else { return "—" }
        let numeral = format.number(value, fraction: 1)
        let unitLabel = unit.resolved(language)
        return unitLabel.isEmpty ? numeral : numeral + " " + unitLabel
    }

    func range(_ first: Double, _ last: Double, unit: LocalizedString) -> String {
        if first == last { return value(first, unit: unit) }
        return format.number(first, fraction: 1) + " – " + value(last, unit: unit)
    }

    func dates(_ group: KnowledgeGroup) -> String {
        let dates = group.points.map(\.date)
        guard let first = dates.min(), let last = dates.max() else { return "—" }
        if first == last { return date(first) }
        return date(first) + " – " + date(last)
    }

    func date(_ date: Date, includingYear: Bool = true) -> String {
        var style = Date.FormatStyle().month(.abbreviated).day().locale(language.locale)
        if includingYear { style = style.year() }
        style.timeZone = timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .current
        return date.formatted(style)
    }
}
