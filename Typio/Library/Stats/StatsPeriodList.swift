import SwiftUI
import TypioCore

/// The middle column while Stats is showing: each period and its time saved.
struct StatsPeriodList: View {
    @Bindable var model: LibraryModel

    var body: some View {
        let insights = model.stats.insights()
        let selection = Binding<StatsPeriod?>(
            get: { model.statsPeriod },
            // Like the sidebar, the list always has a selection.
            set: { if let period = $0 { model.statsPeriod = period } }
        )

        List(selection: selection) {
            ForEach(StatsPeriod.allCases) { period in
                let totals = insights.totals(for: period)
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                        Text(StatsFormat.title(of: period))
                            .font(Typography.rowTitle)
                        Text("\(StatsFormat.number(totals.characters)) characters")
                            .font(Typography.rowPreview)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(StatsFormat.time(forCharacters: totals.characters))
                        .font(Typography.rowStat)
                        .monospacedDigit()
                }
                .padding(.vertical, Layout.SnippetList.rowVerticalPadding)
                .tag(period)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .alternatingRowBackgrounds(.disabled)
    }
}
