import Foundation
import Testing
@testable import TypioCore

@Suite("Typing stats")
struct TypingStatsTests {
    let macA = UUID(), macB = UUID(), email = UUID(), sig = UUID()

    /// Wednesday 11 November 2026, 15:00 UTC.
    let now = Date(timeIntervalSince1970: 1_794_409_200)

    func calendar(firstWeekday: Int = 2, zone: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    func history(_ rows: [(UUID, Int, UUID, Int, Int)], resetAt: Date? = nil) -> TypingStatsHistory {
        var history = TypingStatsHistory(resetAt: resetAt)
        for (device, day, snippet, characters, expansions) in rows {
            history.rows[TypingStatKey(device: device, day: day, snippet: snippet)] = TypingStatCount(characters: characters, expansions: expansions)
        }
        return history
    }

    // MARK: - Characters saved

    @Test func savesTheTextMinusTheShortcut() {
        #expect(TypingSavings.charactersSaved(inserted: "hello@example.com", typed: ";em") == 14)
    }

    @Test func aQuickSearchInsertSavesEverything() {
        #expect(TypingSavings.charactersSaved(inserted: "hello", typed: "") == 5)
    }

    @Test func aSnippetShorterThanItsShortcutSavesNothing() {
        #expect(TypingSavings.charactersSaved(inserted: "hi", typed: ";greeting") == 0)
    }

    @Test func emojiCountsAsOneCharacter() {
        #expect(TypingSavings.charactersSaved(inserted: "👩‍💻🙏", typed: "") == 2)
    }

    @Test func twoHundredCharactersIsAMinute() {
        #expect(TypingSavings.seconds(forCharacters: 200) == 60)
        #expect(TypingSavings.seconds(forCharacters: 38_400) == 11_520)
    }

    @Test func estimatesFromUsesAndRenderedLength() {
        let estimate = TypingSavings.estimate(uses: 3, content: "Hi {{cursor}}there", shortcut: ";h")
        #expect(estimate == TypingStatCount(characters: 3 * 6, expansions: 3))
    }

    // MARK: - Merging

    @Test func mergingARowTwiceDoesntCountItTwice() {
        let a = history([(macA, 20261111, email, 100, 2)])
        #expect(TypingStatsHistory.merge([a, a]) == a)
        #expect(TypingStatsHistory.merge([a, TypingStatsHistory.merge([a, a])]) == a)
    }

    @Test func aRowTakesItsLatestNumbersWhicheverOrderTheyArrive() {
        let older = history([(macA, 20261111, email, 100, 2)])
        let newer = history([(macA, 20261111, email, 160, 3)])
        #expect(TypingStatsHistory.merge([older, newer]) == newer)
        #expect(TypingStatsHistory.merge([newer, older]) == newer)
    }

    @Test func differentMacsAddUp() {
        let merged = TypingStatsHistory.merge([
            history([(macA, 20261111, email, 100, 2)]),
            history([(macB, 20261111, email, 40, 1)]),
        ])
        let insights = TypingStatsInsights(history: merged, now: now, calendar: calendar())
        #expect(insights.totals(for: .today) == TypingStatCount(characters: 140, expansions: 3))
    }

    @Test func theEarliestEstimateWins() {
        let key = TypingStatKey.estimate(snippet: email)
        let first = TypingStatsHistory(rows: [key: TypingStatCount(characters: 500, expansions: 5)])
        // Updated later, so its use count includes uses already in real rows.
        let later = TypingStatsHistory(rows: [key: TypingStatCount(characters: 800, expansions: 8)])
        #expect(TypingStatsHistory.merge([first, later]).rows[key]?.expansions == 5)
        #expect(TypingStatsHistory.merge([later, first]).rows[key]?.expansions == 5)
    }

    @Test func theNewestResetDropsEverythingFromBeforeIt() {
        let reset = Date(timeIntervalSince1970: 2_000_000_000)
        let before = history([(macA, 20261110, email, 900, 9)])
        let after = history([(macB, 20261111, sig, 10, 1)], resetAt: reset)
        let merged = TypingStatsHistory.merge([before, after])
        #expect(merged == after)
        #expect(TypingStatsHistory.merge([after, before]) == after)
    }

    // MARK: - Files

    @Test func survivesAFileRoundTrip() throws {
        let original = history([
            (macA, 20261111, email, 100, 2), (macA, 20261110, sig, 5, 1), (macB, 20261111, email, 7, 1),
        ], resetAt: Date(timeIntervalSince1970: 1_700_000_000.25))
        let document = SyncDocument(device: SyncDevice(id: macA, name: "A"), content: SyncContent(), usage: [:], stats: original)
        let read = try SyncDocument.decode(document.encoded())
        #expect(read.stats == original)
    }

    @Test func anUnchangedHistoryWritesIdenticalBytes() throws {
        let stats = history((0..<50).map { (macA, 20261100 + $0 % 28, UUID(), $0, 1) })
        let device = SyncDevice(id: macA, name: "A")
        let date = Date(timeIntervalSince1970: 0)
        let first = try SyncDocument(device: device, writtenAt: date, content: SyncContent(), usage: [:], stats: stats).encoded()
        let second = try SyncDocument(device: device, writtenAt: date, content: SyncContent(), usage: [:], stats: stats).encoded()
        #expect(first == second)
    }

    @Test func aFileFromAMacWithoutStatsStillReads() throws {
        let document = SyncDocument(device: SyncDevice(id: macA, name: "A"), content: SyncContent(), usage: [:])
        let data = try document.encoded()
        #expect(!String(decoding: data, as: UTF8.self).contains("\"stats\""))
        #expect(try SyncDocument.decode(data).stats.isEmpty)
    }

    // MARK: - Days

    @Test func aDayIsWhereTheMacWasAtTheTime() {
        // The same moment, on either side of midnight.
        let moment = Date(timeIntervalSince1970: 1_794_355_200 + 3600) // 11 Nov 01:00 UTC
        #expect(StatsDay.key(for: moment, calendar: calendar()) == 20261111)
        #expect(StatsDay.key(for: moment, calendar: calendar(zone: "America/Los_Angeles")) == 20261110)
    }

    @Test func dayKeysRoundTrip() throws {
        let date = try #require(StatsDay.date(forKey: 20261103, calendar: calendar()))
        #expect(StatsDay.key(for: date, calendar: calendar()) == 20261103)
    }

    // MARK: - Periods

    @Test func eachPeriodCountsItsOwnDays() {
        let rows = history([
            (macA, 20261111, email, 1, 1),  // today, a Wednesday
            (macA, 20261109, email, 10, 1), // Monday: this week
            (macA, 20261108, email, 100, 1), // Sunday: last week, this month
            (macA, 20261001, email, 1000, 1), // this year
            (macA, 20251231, email, 10000, 1), // last year
        ])
        let insights = TypingStatsInsights(history: rows, now: now, calendar: calendar())
        #expect(insights.totals(for: .today).characters == 1)
        #expect(insights.totals(for: .week).characters == 11)
        #expect(insights.totals(for: .month).characters == 111)
        #expect(insights.totals(for: .year).characters == 1111)
        #expect(insights.totals(for: .allTime).characters == 11111)
    }

    @Test func weeksStartWhereTheRegionSays() {
        let rows = history([(macA, 20261108, email, 100, 1)]) // Sunday
        let monday = TypingStatsInsights(history: rows, now: now, calendar: calendar(firstWeekday: 2))
        let sunday = TypingStatsInsights(history: rows, now: now, calendar: calendar(firstWeekday: 1))
        #expect(monday.totals(for: .week).characters == 0)
        #expect(sunday.totals(for: .week).characters == 100)
    }

    @Test func theEstimateOnlyCountsTowardsAllTime() {
        var rows = history([(macA, 20261111, email, 5, 1)])
        rows.rows[.estimate(snippet: email)] = TypingStatCount(characters: 500, expansions: 50)
        let insights = TypingStatsInsights(history: rows, now: now, calendar: calendar())
        for period in [StatsPeriod.today, .week, .month, .year] {
            #expect(insights.totals(for: period).characters == 5)
            #expect(!insights.report(for: period).includesEstimate)
        }
        #expect(insights.totals(for: .allTime).characters == 505)
        #expect(insights.report(for: .allTime).includesEstimate)
        #expect(insights.report(for: .allTime).bars.reduce(0) { $0 + $1.count.characters } == 5)
    }

    // MARK: - Charts

    @Test func eachPeriodDrawsTheRightBars() {
        let rows = history([(macA, 20261111, email, 5, 1), (macA, 20261105, email, 7, 1)])
        let insights = TypingStatsInsights(history: rows, now: now, calendar: calendar())

        let today = insights.report(for: .today).bars
        #expect(today.count == 7)
        #expect(today.last?.isCurrent == true)
        #expect(today.first?.count.characters == 7)

        let week = insights.report(for: .week).bars
        #expect(week.count == 7)
        #expect(week.filter(\.isCurrent).count == 1)

        #expect(insights.report(for: .month).bars.count == 30)
        let year = insights.report(for: .year).bars
        #expect(year.count == 12)
        #expect(year[10].count.characters == 12)
        #expect(year[10].isCurrent)
    }

    @Test func allTimeUsesMonthsThenYears() {
        let recent = TypingStatsInsights(history: history([(macA, 20261111, email, 5, 1)]), now: now, calendar: calendar())
        #expect(recent.report(for: .allTime).bars.count == 6)
        #expect(recent.report(for: .allTime).bars.first?.unit == .month)

        let old = TypingStatsInsights(history: history([(macA, 20200301, email, 5, 1)]), now: now, calendar: calendar())
        let bars = old.report(for: .allTime).bars
        #expect(bars.first?.unit == .year)
        #expect(bars.count == 7)
        #expect(bars.first?.count.characters == 5)
    }

    // MARK: - Snippets, streak, best day

    @Test func snippetsRankByTypingSavedAcrossMacs() {
        let rows = history([
            (macA, 20261111, email, 50, 5), (macB, 20261111, email, 60, 6), (macA, 20261111, sig, 100, 1),
        ])
        let top = TypingStatsInsights(history: rows, now: now, calendar: calendar()).report(for: .today).snippets
        #expect(top.map(\.snippet) == [email, sig])
        #expect(top[0].count == TypingStatCount(characters: 110, expansions: 11))
    }

    @Test func aStreakSurvivesATodayWithoutExpansionsYet() {
        let rows = history([(macA, 20261110, email, 1, 1), (macB, 20261109, email, 1, 1), (macA, 20261107, email, 1, 1)])
        #expect(TypingStatsInsights(history: rows, now: now, calendar: calendar()).currentStreak == 2)
    }

    @Test func aStreakIncludesToday() {
        let rows = history([(macA, 20261111, email, 1, 1), (macA, 20261110, email, 1, 1)])
        #expect(TypingStatsInsights(history: rows, now: now, calendar: calendar()).currentStreak == 2)
    }

    @Test func aStreakEndsAfterAMissedDay() {
        let rows = history([(macA, 20261109, email, 1, 1)])
        #expect(TypingStatsInsights(history: rows, now: now, calendar: calendar()).currentStreak == 0)
    }

    @Test func theBestDayAddsUpAcrossSnippetsAndMacs() throws {
        let rows = history([
            (macA, 20260101, email, 60, 1), (macB, 20260101, sig, 60, 1), (macA, 20261111, email, 100, 1),
        ])
        let best = try #require(TypingStatsInsights(history: rows, now: now, calendar: calendar()).bestDay)
        #expect(StatsDay.key(for: best.date, calendar: calendar()) == 20260101)
        #expect(best.count.characters == 120)
    }

    @Test func theEstimateIsNeverTheBestDay() {
        var rows = TypingStatsHistory()
        rows.rows[.estimate(snippet: email)] = TypingStatCount(characters: 500, expansions: 50)
        #expect(TypingStatsInsights(history: rows, now: now, calendar: calendar()).bestDay == nil)
    }

    @Test func aLongHistoryAddsUpQuickly() {
        // Ten snippets a day on two Macs for three years.
        var rows = TypingStatsHistory()
        let snippets = (0..<10).map { _ in UUID() }
        for year in 2024...2026 {
            for month in 1...12 {
                for day in 1...28 {
                    for snippet in snippets {
                        rows.rows[TypingStatKey(device: macA, day: year * 10_000 + month * 100 + day, snippet: snippet)] = TypingStatCount(characters: 10, expansions: 1)
                        rows.rows[TypingStatKey(device: macB, day: year * 10_000 + month * 100 + day, snippet: snippet)] = TypingStatCount(characters: 10, expansions: 1)
                    }
                }
            }
        }
        let start = ContinuousClock.now
        let insights = TypingStatsInsights(history: rows, now: now, calendar: calendar())
        for period in StatsPeriod.allCases { _ = insights.report(for: period) }
        #expect(ContinuousClock.now - start < .seconds(1))
    }
}
