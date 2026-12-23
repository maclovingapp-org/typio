import Foundation
import SwiftData
import Testing
import TypioCore
@testable import Typio

@MainActor
@Suite("Typing stats: store and sync", .serialized)
struct TypingStatsStoreTests {
    let scratch = URL.temporaryDirectory.appending(path: "TypioStatsTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    var folder: URL { scratch.appending(path: "Dropbox", directoryHint: .isDirectory) }

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func total(_ mac: SimulatedMac, _ period: StatsPeriod = .allTime) -> TypingStatCount {
        mac.sync.stats.insights().totals(for: period)
    }

    private func rows(in context: ModelContext) -> [TypingStat] {
        (try? context.fetch(FetchDescriptor<TypingStat>())) ?? []
    }

    private func use(_ mac: SimulatedMac, _ snippet: UUID, saving characters: Int) {
        mac.sync.stats.record(snippetID: snippet, charactersSaved: characters)
        mac.context.saveChanges()
    }

    // MARK: - Recording

    @Test func recordingAddsToOneRowPerDayAndSnippet() {
        let mac = SimulatedMac("A", scratch: scratch)
        let snippet = UUID()
        use(mac, snippet, saving: 10)
        use(mac, snippet, saving: 15)
        #expect(rows(in: mac.context).count == 1)
        #expect(total(mac, .today) == TypingStatCount(characters: 25, expansions: 2))
    }

    @Test func theHistoryReadsBackFromTheStore() {
        let mac = SimulatedMac("A", scratch: scratch)
        use(mac, UUID(), saving: 10)
        mac.sync.stats.reload()
        #expect(total(mac) == TypingStatCount(characters: 10, expansions: 1))
    }

    @Test func usingASnippetRecordsBothItsCountAndItsStats() {
        let container = TestContainers.make()
        let stats = TypingStatsStore(context: container.mainContext, device: UUID(), defaults: throwawayDefaults())
        let service = ExpansionService(container: container, stats: stats)
        let snippet = Snippet(name: "Email", shortcut: ";em", content: "hello@example.com")
        container.mainContext.insert(snippet)
        container.mainContext.saveChanges()

        service.recordUse(ofSnippetWithID: snippet.id, charactersSaved: 14)
        #expect(snippet.usageCount == 1)
        #expect(stats.history.rows.values.first == TypingStatCount(characters: 14, expansions: 1))
        #expect(!container.mainContext.hasChanges)
    }

    @Test func storesOnlyCountsAndIdentifiers() throws {
        let mac = SimulatedMac("A", scratch: scratch)
        let snippet = mac.add("Secret", shortcut: ";s", content: "my private text")
        use(mac, snippet.id, saving: 14)
        let row = try #require(rows(in: mac.context).first)
        #expect(row.snippetID == snippet.id)
        #expect(row.characters == 14)
        let encoded = try TypingStatsHistory.merge([mac.sync.stats.history]).encodedForTest()
        #expect(!encoded.contains("private"))
        #expect(!encoded.contains("Secret"))
    }

    // MARK: - Folder sync

    @Test func historyAddsUpAcrossMacsWithoutCountingTwice() async {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        let snippet = a.add("Email").id
        await a.sync.connect(to: folder)
        await b.sync.connect(to: folder)

        use(a, snippet, saving: 100)
        use(b, snippet, saving: 40)
        for _ in 0..<3 {
            await a.sync.syncNow()
            await b.sync.syncNow()
        }
        let expected = TypingStatCount(characters: 140, expansions: 2)
        #expect(total(a) == expected)
        #expect(total(b) == expected)
        #expect(total(a, .today) == expected)

        use(a, snippet, saving: 10)
        await a.sync.syncNow()
        await b.sync.syncNow()
        await a.sync.syncNow()
        #expect(total(b).characters == 150)
        #expect(total(a).characters == 150)
    }

    @Test func aNewMacReceivesTheWholeHistory() async {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        let snippet = a.add("Email").id
        use(a, snippet, saving: 100)
        await a.sync.connect(to: folder)
        await b.sync.connect(to: folder)
        #expect(total(b).characters == 100)

        b.sync.stats.reload()
        #expect(total(b).characters == 100)
    }

    @Test func expansionsDuringASyncArentLost() async {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        let snippet = a.add("Email").id
        await a.sync.connect(to: folder)
        await b.sync.connect(to: folder)
        use(a, snippet, saving: 10)
        await a.sync.syncNow()

        // B's merged result will know nothing of what happens here meanwhile.
        b.sync.stats.apply(TypingStatsHistory(rows: [
            TypingStatKey(device: UUID(), day: 20260101, snippet: snippet): TypingStatCount(characters: 5, expansions: 1),
        ]))
        use(b, snippet, saving: 20)
        await b.sync.syncNow()
        #expect(total(b).characters == 35)
    }

    @Test func deletingASnippetKeepsItsTypingSaved() async throws {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        let snippet = a.add("Email")
        use(a, snippet.id, saving: 100)
        await a.sync.connect(to: folder)
        await b.sync.connect(to: folder)

        a.context.delete(snippet)
        a.context.saveChanges()
        await a.sync.syncNow()
        await b.sync.syncNow()
        #expect(b.snippet(named: "Email") == nil)
        #expect(total(a).characters == 100)
        #expect(total(b).characters == 100)
    }

    @Test func aResetReachesEveryMacAndStaysReset() async {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        let snippet = a.add("Email").id
        await a.sync.connect(to: folder)
        await b.sync.connect(to: folder)
        use(a, snippet, saving: 100)
        use(b, snippet, saving: 40)
        await a.sync.syncNow()
        await b.sync.syncNow()
        await a.sync.syncNow()

        a.sync.stats.reset()
        // B uses it before hearing about the reset, so B's rows are older than it.
        use(b, snippet, saving: 5)
        await a.sync.syncNow()
        await b.sync.syncNow()
        await a.sync.syncNow()
        #expect(total(a) == .zero)
        #expect(total(b) == .zero)

        // History after the reset counts everywhere, from the reset's rows on.
        use(b, snippet, saving: 7)
        await b.sync.syncNow()
        await a.sync.syncNow()
        #expect(total(a).characters == 7)
        #expect(total(b).characters == 7)
        a.sync.stats.reload()
        #expect(total(a).characters == 7)
    }

    // MARK: - Past use

    @Test func pastUseSeedsAllTimeOnlyAndOnlyOnce() {
        let mac = SimulatedMac("A", scratch: scratch)
        let snippet = mac.add("Email", shortcut: ";em", content: "hello@example.com")
        snippet.usageCount = 3
        mac.context.saveChanges()

        mac.sync.stats.seedFromPastUse()
        #expect(total(mac) == TypingStatCount(characters: 42, expansions: 3))
        #expect(total(mac, .today) == .zero)

        snippet.usageCount = 30
        mac.sync.stats.seedFromPastUse()
        #expect(total(mac).expansions == 3)
    }

    @Test func seedingOnTwoMacsCountsPastUseOnce() async {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        let snippet = a.add("Email", shortcut: ";em", content: "hello@example.com")
        snippet.usageCount = 3
        a.context.saveChanges()
        await a.sync.connect(to: folder)
        await b.sync.connect(to: folder)
        #expect(b.snippet(named: "Email")?.usageCount == 3)

        a.sync.stats.seedFromPastUse()
        // A carries on, then B updates: B's use count includes A's new use.
        use(a, snippet.id, saving: 14)
        snippet.usageCount += 1
        a.context.saveChanges()
        await a.sync.syncNow()
        await b.sync.syncNow()
        b.defaults.set(false, forKey: SettingsKey.typingStatsSeeded)
        b.sync.stats.seedFromPastUse()
        await b.sync.syncNow()
        await a.sync.syncNow()

        let expected = TypingStatCount(characters: 3 * 14 + 14, expansions: 4)
        #expect(total(a) == expected)
        #expect(total(b) == expected)
    }

    @Test func aResetIsntUndoneByAMacThatSeedsLater() async {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        let snippet = a.add("Email", shortcut: ";em", content: "hello@example.com")
        snippet.usageCount = 3
        a.context.saveChanges()
        await a.sync.connect(to: folder)
        await b.sync.connect(to: folder)
        a.sync.stats.seedFromPastUse()
        a.sync.stats.reset()
        await a.sync.syncNow()
        await b.sync.syncNow()

        b.sync.stats.seedFromPastUse()
        await b.sync.syncNow()
        await a.sync.syncNow()
        #expect(total(a) == .zero)
        #expect(total(b) == .zero)
    }

    // MARK: - iCloud: rows arriving from other Macs

    @Test func iCloudCopiesOfARowMerge() {
        let container = TestContainers.make()
        let context = container.mainContext
        let key = TypingStatKey(device: UUID(), day: 20261106, snippet: UUID())
        context.insert(TypingStat(key: key, count: TypingStatCount(characters: 10, expansions: 1), resetAt: nil))
        context.insert(TypingStat(key: key, count: TypingStatCount(characters: 30, expansions: 3), resetAt: nil))
        context.saveChanges()

        let stats = TypingStatsStore(context: context, device: UUID(), defaults: throwawayDefaults())
        #expect(stats.history.rows[key]?.characters == 30)
        #expect(SyncMaintenance.mergeDuplicates(in: context) == 1)
        let rows = rows(in: context)
        #expect(rows.count == 1)
        #expect(rows.first?.characters == 30)
    }

    @Test func iCloudRowsFromDifferentMacsAddUp() {
        let container = TestContainers.make()
        let context = container.mainContext
        let snippet = UUID()
        let today = StatsDay.key(for: .now, calendar: .current)
        for characters in [10, 30] {
            let key = TypingStatKey(device: UUID(), day: today, snippet: snippet)
            context.insert(TypingStat(key: key, count: TypingStatCount(characters: characters, expansions: 1), resetAt: nil))
        }
        context.saveChanges()
        #expect(SyncMaintenance.mergeDuplicates(in: context) == 0)
        let stats = TypingStatsStore(context: context, device: UUID(), defaults: throwawayDefaults())
        #expect(stats.insights().totals(for: .today).characters == 40)
    }

    @Test func aResetArrivingThroughICloudClearsOlderRowsAndKeepsNewerOnes() {
        let container = TestContainers.make()
        let context = container.mainContext
        let reset = Date.now.addingTimeInterval(-60)
        let older = TypingStatKey(device: UUID(), day: 20260101, snippet: UUID())
        let newer = TypingStatKey(device: UUID(), day: 20260102, snippet: UUID())
        let marker = TypingStatKey(device: TypingStatKey.estimateDevice, day: TypingStat.resetMarkerDay, snippet: TypingStatKey.estimateDevice)
        context.insert(TypingStat(key: older, count: TypingStatCount(characters: 900, expansions: 9), resetAt: nil))
        context.insert(TypingStat(key: newer, count: TypingStatCount(characters: 5, expansions: 1), resetAt: reset))
        context.insert(TypingStat(key: marker, count: .zero, resetAt: reset))
        context.saveChanges()

        let stats = TypingStatsStore(context: context, device: UUID(), defaults: throwawayDefaults())
        #expect(stats.history.rows == [newer: TypingStatCount(characters: 5, expansions: 1)])
        #expect(SyncMaintenance.mergeDuplicates(in: context) == 1)
        #expect(rows(in: context).count == 2)
        stats.reload()
        #expect(stats.history.resetAt == reset)
        #expect(stats.history.rows.count == 1)
    }

    // MARK: - Migration

    @Test func aV2LibraryUpgradesAndKeepsEverything() throws {
        let url = scratch.appending(path: "Typio.store")
        let snippetID: UUID
        do {
            let schema = Schema(versionedSchema: TypioSchemaV2.self)
            let container = try ModelContainer(
                for: schema,
                configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            )
            let snippet = TypioSchemaV2.Snippet(name: "Email", shortcut: ";em", content: "hello@example.com")
            snippet.usageCount = 7
            container.mainContext.insert(snippet)
            try container.mainContext.save()
            snippetID = snippet.id
        }

        let schema = Schema(versionedSchema: TypioSchemaV3.self)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: TypioMigrationPlan.self,
            configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        )
        let context = container.mainContext
        let snippets = try context.fetch(FetchDescriptor<Snippet>())
        #expect(snippets.count == 1)
        #expect(snippets.first?.id == snippetID)
        #expect(snippets.first?.usageCount == 7)
        #expect(try context.fetch(FetchDescriptor<TypingStat>()).isEmpty)

        let stats = TypingStatsStore(context: context, device: UUID(), defaults: throwawayDefaults())
        stats.seedFromPastUse()
        #expect(stats.insights().totals(for: .allTime) == TypingStatCount(characters: 7 * 14, expansions: 7))
        stats.record(snippetID: snippetID, charactersSaved: 14)
        try context.save()
        #expect(try context.fetch(FetchDescriptor<TypingStat>()).count == 2)
    }

    // MARK: - Window

    @Test func showingStatsLeavesNoSnippetSelected() {
        let container = TestContainers.make()
        let store = SnippetStore(context: container.mainContext)
        let model = LibraryModel(store: store, stats: TypingStatsStore(context: container.mainContext, device: UUID(), defaults: throwawayDefaults()))
        let snippet = store.createSnippet(in: nil)
        model.snippetSelection = [snippet.id]
        model.sidebarSelection = .stats
        #expect(model.snippetSelection.isEmpty)
        #expect(model.hasSelection == false)

        model.newSnippet()
        #expect(model.sidebarSelection == .all)
    }

    @Test func statsRoundTripsAsARestoredDestination() {
        #expect(SidebarItem(rawValue: SidebarItem.stats.rawValue) == .stats)
    }

    private func throwawayDefaults() -> UserDefaults {
        UserDefaults(suiteName: "app.typio.tests.\(UUID().uuidString)")!
    }
}

private extension TypingStatsHistory {
    func encodedForTest() throws -> String {
        String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
    }
}
