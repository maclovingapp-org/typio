import Charts
import SwiftUI
import TypioCore

/// The detail column while Stats is showing: how much typing the selected
/// period saved, over time and by snippet.
struct StatsDetailView: View {
    @Bindable var model: LibraryModel

    var body: some View {
        let insights = model.stats.insights()
        let report = insights.report(for: model.statsPeriod)

        Group {
            if insights.isEmpty {
                ContentUnavailableView {
                    Label("No Typing Saved Yet", systemImage: Symbol.stats)
                } description: {
                    Text("Use a shortcut anywhere on your Mac, and the typing it saved shows up here.")
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.xxxLarge) {
                        StatsHero(report: report)
                        StatsTiles(report: report, streak: insights.currentStreak, bestDay: insights.bestDay)
                        StatsChart(report: report)
                        StatsTopSnippets(snippets: topSnippets(in: report))
                        StatsFootnote(includesEstimate: report.includesEstimate)
                    }
                    .padding(.horizontal, Layout.Editor.horizontalInset)
                    .padding(.vertical, Layout.Editor.topInset)
                    .frame(maxWidth: Layout.Stats.contentMaxWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .alert("Reset your stats?", isPresented: $model.isConfirmingStatsReset) {
            Button("Reset", role: .destructive) { model.stats.reset() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears your typing history on this Mac and every Mac that syncs with it. Your snippets aren’t affected. You can’t undo this action.")
        }
    }

    /// The period's top snippets that still exist. Deleted ones count towards
    /// the totals, but their names are gone. Trashed ones can still come back.
    private func topSnippets(in report: StatsReport) -> [StatsTopSnippets.Item] {
        let records = Dictionary(model.library.records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return report.snippets.lazy
            .compactMap { total in
                records[total.snippet].map { record in
                    StatsTopSnippets.Item(id: total.snippet, name: record.name, shortcut: record.shortcut, count: total.count)
                }
            }
            .prefix(StatsTopSnippets.limit)
            .map { $0 }
    }
}

private struct StatsHero: View {
    let report: StatsReport

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xSmall) {
            Text(StatsFormat.dates(of: report))
                .font(Typography.message)
                .foregroundStyle(.secondary)
            Text(StatsFormat.time(forCharacters: report.totals.characters))
                .font(Typography.statsHero)
                .foregroundStyle(.tint)
                .contentTransition(.numericText())
                .animation(.smooth, value: report.totals.characters)
            Text("of typing saved")
                .font(Typography.placeholderTitle)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct StatsTiles: View {
    let report: StatsReport
    let streak: Int
    let bestDay: StatsBestDay?

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.medium), count: 2),
            alignment: .leading,
            spacing: Spacing.medium
        ) {
            StatsTile(symbol: Symbol.characters, value: StatsFormat.number(report.totals.characters), label: "Characters")
            StatsTile(symbol: Symbol.expansions, value: StatsFormat.number(report.totals.expansions), label: "Expansions")
            StatsTile(symbol: Symbol.streak, value: streak == 1 ? String(localized: "1 day") : String(localized: "\(streak) days"), label: "Current Streak")
            StatsTile(
                symbol: Symbol.bestDay,
                value: bestDay.map { StatsFormat.time(forCharacters: $0.count.characters) } ?? "–",
                label: "Best Day",
                detail: bestDay?.date.formatted(.dateTime.month(.abbreviated).day().year())
            )
        }
    }
}

private struct StatsTile: View {
    let symbol: String
    let value: String
    let label: LocalizedStringKey
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            // A fixed height, as symbols differ, so the numbers line up across tiles.
            Image(systemName: symbol)
                .foregroundStyle(.tint)
                .frame(height: Layout.Stats.tileIconHeight)
                .accessibilityHidden(true)
            Text(value)
                .font(Typography.statsTile)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                // Every tile keeps the line, so they all stay the same height.
                Text(detail ?? " ")
                    .accessibilityHidden(detail == nil)
            }
            .font(Typography.message)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.large)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: Layout.Stats.tileCornerRadius))
        .accessibilityElement(children: .combine)
    }
}

private struct StatsChart: View {
    let report: StatsReport

    var body: some View {
        // Whichever unit keeps the axis in readable numbers.
        let largest = report.bars.map { Double(TypingSavings.seconds(forCharacters: $0.count.characters)) }.max() ?? 0
        let unit = AxisUnit(largestSeconds: largest)

        VStack(alignment: .leading, spacing: Spacing.large) {
            Text(title)
                .font(Typography.statsSection)
            Chart(report.bars) { bar in
                BarMark(
                    // Categories rather than a date scale: each bar gets an
                    // equal slot, with its label centered exactly under it.
                    x: .value("Date", axisKey(bar)),
                    y: .value("Time Saved", Double(TypingSavings.seconds(forCharacters: bar.count.characters)) / unit.seconds)
                )
                .foregroundStyle(Color.accentColor.opacity(bar.isCurrent ? 1 : 0.45))
                .cornerRadius(Spacing.xSmall)
                .accessibilityLabel(bar.start.formatted(bar.accessibilityFormat))
                .accessibilityValue(StatsFormat.time(forCharacters: bar.count.characters))
            }
            .chartYScale(domain: 0...max(largest / unit.seconds, 1))
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let amount = value.as(Double.self) { Text(unit.label(amount)) }
                    }
                }
            }
            .chartXAxis { xAxis }
            .frame(height: Layout.Stats.chartHeight)
        }
    }

    private var title: String {
        switch report.period {
        case .today: String(localized: "Last 7 Days")
        case .week: String(localized: "By Day")
        case .month: String(localized: "By Day")
        case .year: String(localized: "By Month")
        case .allTime: report.bars.first?.unit == .year ? String(localized: "By Year") : String(localized: "By Month")
        }
    }

    private func axisKey(_ bar: StatsBar) -> String {
        bar.start.formatted(.iso8601.year().month().day())
    }

    private var xAxis: some AxisContent {
        // With many bars, only every few get a label.
        let stride = report.bars.count > 14 ? max(report.bars.count / 6, 1) : 1
        let labeled = report.bars.enumerated().filter { $0.offset % stride == 0 }.map(\.element)
        let labels = Dictionary(labeled.map { (axisKey($0), $0.start.formatted(report.axisFormat)) }, uniquingKeysWith: { first, _ in first })
        return AxisMarks(values: labeled.map(axisKey)) { value in
            AxisValueLabel(collisionResolution: .disabled) {
                if let key = value.as(String.self), let label = labels[key] { Text(label) }
            }
        }
    }

    private struct AxisUnit {
        let seconds: Double
        private let kind: Kind

        private enum Kind { case seconds, minutes, hours }

        init(largestSeconds: Double) {
            if largestSeconds >= 2 * 3600 {
                seconds = 3600
                kind = .hours
            } else if largestSeconds >= 120 {
                seconds = 60
                kind = .minutes
            } else {
                seconds = 1
                kind = .seconds
            }
        }

        func label(_ amount: Double) -> String {
            let number = amount.formatted(.number.precision(.fractionLength(0...1)))
            return switch kind {
            case .seconds: String(localized: "\(number) sec")
            case .minutes: String(localized: "\(number) min")
            case .hours: String(localized: "\(number) h")
            }
        }
    }
}

private extension StatsBar {
    var accessibilityFormat: Date.FormatStyle {
        switch unit {
        case .day: .dateTime.month(.wide).day()
        case .month: .dateTime.month(.wide).year()
        case .year: .dateTime.year()
        }
    }
}

private extension StatsReport {
    var axisFormat: Date.FormatStyle {
        switch (period, bars.first?.unit) {
        case (.today, _), (.week, _): .dateTime.weekday(.abbreviated)
        case (.month, _): .dateTime.day()
        case (.year, _): .dateTime.month(.narrow)
        case (_, .year): .dateTime.year()
        default: .dateTime.month(.abbreviated).year(.twoDigits)
        }
    }
}

struct StatsTopSnippets: View {
    struct Item: Identifiable {
        let id: UUID
        let name: String
        let shortcut: String
        let count: TypingStatCount
    }

    static let limit = 5

    let snippets: [Item]

    var body: some View {
        if !snippets.isEmpty {
            let largest = max(snippets.map(\.count.characters).max() ?? 1, 1)
            VStack(alignment: .leading, spacing: Spacing.large) {
                Text("Top Snippets")
                    .font(Typography.statsSection)
                ForEach(snippets) { item in
                    VStack(alignment: .leading, spacing: Spacing.small) {
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.medium) {
                            Text(item.name.isEmpty ? String(localized: "Untitled Snippet") : item.name)
                                .font(Typography.rowTitle)
                                .lineLimit(1)
                            Text(item.shortcut)
                                .font(Typography.rowShortcut)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Text(StatsFormat.time(forCharacters: item.count.characters))
                                .font(Typography.rowStat)
                                .monospacedDigit()
                            Text(item.count.expansions == 1 ? String(localized: "1 use") : String(localized: "\(StatsFormat.number(item.count.expansions)) uses"))
                                .font(Typography.rowPreview)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(minWidth: Layout.Stats.useCountWidth, alignment: .trailing)
                        }
                        // A share of the top snippet, drawn so it never affects the row's height.
                        Capsule()
                            .fill(.quaternary)
                            .frame(height: Layout.Stats.shareBarHeight)
                            .overlay(alignment: .leading) {
                                GeometryReader { geometry in
                                    Capsule()
                                        .fill(.tint)
                                        .frame(width: max(Layout.Stats.shareBarHeight, geometry.size.width * Double(item.count.characters) / Double(largest)))
                                }
                            }
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private struct StatsFootnote: View {
    let includesEstimate: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xSmall) {
            Text("Time is estimated at 40 words a minute. Typio keeps only daily counts, never what you type.")
            if includesEstimate {
                Text("All Time includes an estimate of your use from before Typio kept stats.")
            }
        }
        .font(Typography.message)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
