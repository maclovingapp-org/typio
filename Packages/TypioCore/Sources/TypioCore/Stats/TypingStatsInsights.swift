import Foundation

/// The stretches of time the stats can show.
public enum StatsPeriod: String, CaseIterable, Identifiable, Sendable {
    case today
    case week
    case month
    case year
    case allTime

    public var id: String { rawValue }
}

/// What expanding a snippet is worth.
public enum TypingSavings {
    /// 40 words a minute at the usual 5 characters a word.
    public static let charactersPerMinute = 200

    /// Characters the user didn't have to type. A snippet shorter than its
    /// shortcut saved nothing, rather than costing something. Characters are
    /// what you'd press, so an emoji is one, however it's encoded.
    public static func charactersSaved(inserted: String, typed: String) -> Int {
        max(0, inserted.count - typed.count)
    }

    public static func seconds(forCharacters characters: Int) -> Int {
        characters * 60 / charactersPerMinute
    }

    /// An estimate of the typing a snippet saved before history was kept.
    public static func estimate(uses: Int, content: String, shortcut: String) -> TypingStatCount {
        let rendered = SnippetRenderer.render(content, context: SnippetRenderContext(clipboard: nil)).text
        return TypingStatCount(characters: uses * charactersSaved(inserted: rendered, typed: shortcut), expansions: uses)
    }
}

/// Converts between dates and the `yyyymmdd` days that history is filed under.
///
/// A day is stored as written on the calendar where the Mac was, not as a
/// moment in time, so Tuesday's typing stays on Tuesday after travelling.
public enum StatsDay {
    public static func key(for date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }

    public static func date(forKey key: Int, calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: key / 10_000, month: key / 100 % 100, day: key % 100))
    }
}

/// One bar of the chart.
public struct StatsBar: Identifiable, Hashable, Sendable {
    public enum Unit: Sendable { case day, month, year }

    public let start: Date
    public let unit: Unit
    public let count: TypingStatCount
    /// Holds today.
    public let isCurrent: Bool

    public var id: Date { start }
}

public struct StatsSnippetTotal: Identifiable, Hashable, Sendable {
    public let snippet: UUID
    public let count: TypingStatCount

    public var id: UUID { snippet }
}

public struct StatsBestDay: Hashable, Sendable {
    public let date: Date
    public let count: TypingStatCount
}

public struct StatsReport: Sendable {
    public let period: StatsPeriod
    public let totals: TypingStatCount
    public let bars: [StatsBar]
    /// Every snippet used in the period, most typing saved first.
    public let snippets: [StatsSnippetTotal]
    /// Part of the totals is an estimate of use from before history was kept.
    public let includesEstimate: Bool
    /// The first and last day of the period, or `nil` for All Time.
    public let interval: ClosedRange<Date>?
}

/// Answers questions about a history as of one day. Adds the rows up once, so
/// each question afterwards is quick.
public struct TypingStatsInsights: Sendable {
    private let calendar: Calendar
    private let today: Date
    private let todayKey: Int
    private let rows: [(day: Int, snippet: UUID, count: TypingStatCount)]
    private let byDay: [Int: TypingStatCount]

    public init(history: TypingStatsHistory, now: Date, calendar: Calendar) {
        self.calendar = calendar
        today = calendar.startOfDay(for: now)
        todayKey = StatsDay.key(for: now, calendar: calendar)
        rows = history.rows.map { (day: $0.key.day, snippet: $0.key.snippet, count: $0.value) }
        var byDay: [Int: TypingStatCount] = [:]
        for row in rows where row.day != TypingStatKey.estimateDay {
            byDay[row.day, default: .zero] = byDay[row.day, default: .zero] + row.count
        }
        self.byDay = byDay
    }

    public var isEmpty: Bool { rows.isEmpty }

    /// The period's totals: the cheap version of a report, for a list of periods.
    public func totals(for period: StatsPeriod) -> TypingStatCount {
        let range = dayRange(for: period)
        return rows.reduce(into: .zero) { total, row in
            if range.contains(row.day) { total = total + row.count }
        }
    }

    public func report(for period: StatsPeriod) -> StatsReport {
        let range = dayRange(for: period)
        var bySnippet: [UUID: TypingStatCount] = [:]
        var totals = TypingStatCount.zero
        var includesEstimate = false
        for row in rows where range.contains(row.day) {
            totals = totals + row.count
            bySnippet[row.snippet, default: .zero] = bySnippet[row.snippet, default: .zero] + row.count
            if row.day == TypingStatKey.estimateDay { includesEstimate = true }
        }
        let snippets = bySnippet.map { StatsSnippetTotal(snippet: $0.key, count: $0.value) }
            .sorted {
                if $0.count.characters != $1.count.characters { return $0.count.characters > $1.count.characters }
                if $0.count.expansions != $1.count.expansions { return $0.count.expansions > $1.count.expansions }
                return $0.snippet.uuidString < $1.snippet.uuidString
            }
        return StatsReport(
            period: period, totals: totals, bars: bars(for: period), snippets: snippets,
            includesEstimate: includesEstimate, interval: interval(for: period)
        )
    }

    /// Days in a row with at least one expansion, on any Mac, up to today. A
    /// streak still stands if today hasn't had one yet: the day isn't over.
    public var currentStreak: Int {
        var day = today
        if (byDay[todayKey]?.expansions ?? 0) == 0 {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return 0 }
            day = yesterday
        }
        var streak = 0
        while (byDay[StatsDay.key(for: day, calendar: calendar)]?.expansions ?? 0) > 0 {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return streak
    }

    /// The day with the most typing saved. On a tie, the most recent.
    public var bestDay: StatsBestDay? {
        byDay.filter { $0.value.characters > 0 }
            .max { ($0.value.characters, $0.key) < ($1.value.characters, $1.key) }
            .flatMap { key, count in
                StatsDay.date(forKey: key, calendar: calendar).map { StatsBestDay(date: $0, count: count) }
            }
    }

    // MARK: - Periods

    private func interval(for period: StatsPeriod) -> ClosedRange<Date>? {
        let component: Calendar.Component
        switch period {
        case .today: return today...today
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        case .allTime: return nil
        }
        guard let interval = calendar.dateInterval(of: component, for: today),
              let last = calendar.date(byAdding: .day, value: -1, to: interval.end) else { return today...today }
        return interval.start...last
    }

    /// All Time is the only range that reaches the undated estimate.
    private func dayRange(for period: StatsPeriod) -> ClosedRange<Int> {
        guard let interval = interval(for: period) else { return Int.min...Int.max }
        return StatsDay.key(for: interval.lowerBound, calendar: calendar)...StatsDay.key(for: interval.upperBound, calendar: calendar)
    }

    // MARK: - Chart

    private func bars(for period: StatsPeriod) -> [StatsBar] {
        switch period {
        case .today:
            // There's no hourly data, so today is shown in its week's context.
            guard let start = calendar.date(byAdding: .day, value: -6, to: today) else { return [] }
            return dayBars(from: start, through: today)
        case .week, .month:
            guard let interval = interval(for: period) else { return [] }
            return dayBars(from: interval.lowerBound, through: interval.upperBound)
        case .year:
            guard let start = calendar.dateInterval(of: .year, for: today)?.start else { return [] }
            return monthBars(from: start, count: calendar.range(of: .month, in: .year, for: today)?.count ?? 12)
        case .allTime:
            return allTimeBars()
        }
    }

    private func dayBars(from start: Date, through end: Date) -> [StatsBar] {
        var bars: [StatsBar] = []
        var day = start
        while day <= end {
            let key = StatsDay.key(for: day, calendar: calendar)
            bars.append(StatsBar(start: day, unit: .day, count: byDay[key] ?? .zero, isCurrent: key == todayKey))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return bars
    }

    private func monthBars(from start: Date, count: Int) -> [StatsBar] {
        let byMonth = sumDays { $0 / 100 }
        let currentMonth = todayKey / 100
        return (0..<count).compactMap { offset in
            guard let month = calendar.date(byAdding: .month, value: offset, to: start) else { return nil }
            let key = StatsDay.key(for: month, calendar: calendar) / 100
            return StatsBar(start: month, unit: .month, count: byMonth[key] ?? .zero, isCurrent: key == currentMonth)
        }
    }

    /// Months while they fit, years once there are too many. At least six
    /// months, so a new history doesn't draw one enormous bar.
    private func allTimeBars() -> [StatsBar] {
        guard let thisMonth = calendar.dateInterval(of: .month, for: today)?.start,
              let earliest = calendar.date(byAdding: .month, value: -5, to: thisMonth) else { return [] }
        let first = byDay.keys.min().flatMap { StatsDay.date(forKey: $0, calendar: calendar) }
            .flatMap { calendar.dateInterval(of: .month, for: $0)?.start } ?? earliest
        let start = min(first, earliest)
        let months = (calendar.dateComponents([.month], from: start, to: thisMonth).month ?? 0) + 1
        if months <= 24 { return monthBars(from: start, count: months) }

        let byYear = sumDays { $0 / 10_000 }
        let firstYear = calendar.component(.year, from: start)
        let thisYear = calendar.component(.year, from: today)
        return (firstYear...thisYear).compactMap { year in
            calendar.date(from: DateComponents(year: year)).map {
                StatsBar(start: $0, unit: .year, count: byYear[year] ?? .zero, isCurrent: year == thisYear)
            }
        }
    }

    private func sumDays(by bucket: (Int) -> Int) -> [Int: TypingStatCount] {
        var sums: [Int: TypingStatCount] = [:]
        for (day, count) in byDay {
            sums[bucket(day), default: .zero] = sums[bucket(day), default: .zero] + count
        }
        return sums
    }
}
