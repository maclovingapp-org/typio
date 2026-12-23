import Foundation
import SwiftData
import Testing
import TypioCore
@testable import Typio

/// Measures the app-side work that runs after every library save.
@MainActor
@Suite("Performance baselines")
struct PerformanceBaselineTests {
    let container = TestContainers.make()

    /// Appends to the file named by TYPIO_BASELINE_FILE, when set, since test
    /// hosts' standard output isn't shown by xcodebuild.
    func report(_ line: String) {
        guard let path = ProcessInfo.processInfo.environment["TYPIO_BASELINE_FILE"],
              let handle = FileHandle(forWritingAtPath: path) ?? {
                  FileManager.default.createFile(atPath: path, contents: nil)
                  return FileHandle(forWritingAtPath: path)
              }() else { return }
        handle.seekToEndOfFile()
        handle.write(Data((line + "\n").utf8))
        try? handle.close()
    }

    func makeLibrary(_ count: Int) throws {
        let context = container.mainContext
        for number in 0..<count {
            context.insert(Snippet(name: "Generated Snippet \(number)", shortcut: ";gen\(number)", content: String(repeating: "Lorem ipsum dolor sit amet. ", count: 20)))
        }
        try context.save()
    }

    @Test func rebuildingTheExpansionIndex() throws {
        try makeLibrary(5_000)
        let service = ExpansionService(container: container)
        service.rebuildIndex()
        let clock = ContinuousClock()
        let elapsed = clock.measure { for _ in 0..<5 { service.rebuildIndex() } } / 5
        report("rebuildIndex \(elapsed) with 5,000 snippets")
    }

    @Test func savesAfterExpanding() throws {
        try makeLibrary(5_000)
        let service = ExpansionService(container: container)
        service.startIndexing()
        let snippets = try container.mainContext.fetch(FetchDescriptor<Snippet>())
        let clock = ContinuousClock()
        let usage = clock.measure {
            for snippet in snippets.prefix(20) {
                snippet.usageCount += 1
                try? container.mainContext.save()
            }
        } / 20
        let edit = clock.measure {
            for (index, snippet) in snippets.prefix(20).enumerated() {
                snippet.content = "Edited \(index)"
                try? container.mainContext.save()
            }
        } / 20
        report("save after an expansion \(usage), save after an edit \(edit) (including SwiftData's save) with 5,000 snippets")
    }

    @Test func openingQuickSearch() throws {
        try makeLibrary(5_000)
        let context = container.mainContext
        let model = QuickSearchModel()
        let library = LibraryIndex(context: context)
        let clock = ContinuousClock()
        let firstLoad = clock.measure { _ = library.records }
        let firstOpen = clock.measure { model.load(library.records, library: library) }
        let laterOpen = clock.measure { model.load(library.records, library: library) }
        report("Quick Search: library index load \(firstLoad) (once), first open \(firstOpen), later opens \(laterOpen) with 5,000 snippets")
    }

    @Test func syncingAFolder() async throws {
        try makeLibrary(5_000)
        let folder = URL.temporaryDirectory.appending(path: "TypioSyncBaseline-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = LibraryIndex(context: container.mainContext)
        let sync = FolderSync(context: container.mainContext, library: library, defaults: UserDefaults(suiteName: "baseline.\(UUID())")!,
                              keyStore: MemorySyncKeyStore(), stateDirectory: folder.appending(path: "state"),
                              device: .init(id: UUID(), name: "Baseline"), observesChanges: false)
        let clock = ContinuousClock()
        let first = await clock.measure { await sync.connect(to: folder) }
        let idle = await clock.measure { await sync.syncNow() }
        let snippet = try #require(try container.mainContext.fetch(FetchDescriptor<Snippet>()).first)
        snippet.content = "edited"
        snippet.touch()
        container.mainContext.saveChanges()
        let edit = await clock.measure { await sync.syncNow() }
        let size = try FileManager.default.contentsOfDirectory(at: folder.appending(path: "Typio Sync/Macs"), includingPropertiesForKeys: [.fileSizeKey])
            .compactMap { try $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }.reduce(0, +)
        report("folder sync: first \(first), nothing changed \(idle), after an edit \(edit); file \(size / 1024) KB with 5,000 snippets")
    }

    @Test func rebuildBreakdown() throws {
        try makeLibrary(5_000)
        let context = container.mainContext
        let clock = ContinuousClock()
        let descriptor = FetchDescriptor<Snippet>(predicate: #Predicate { $0.trashedAt == nil && $0.isEnabled })
        _ = try context.fetch(descriptor)
        var snippets: [Snippet] = []
        let fetch = clock.measure { snippets = (try? context.fetch(descriptor)) ?? [] }
        let byString = clock.measure { _ = snippets.sorted { $0.id.uuidString < $1.id.uuidString } }
        let byUUID = clock.measure { _ = snippets.sorted { $0.id < $1.id } }
        var entries: [ExpansionEntry] = []
        let build = clock.measure { entries = ExpansionService.expansionEntries(for: snippets, defaultTrigger: .space) }
        let copy = entries.map { $0 }
        let compare = clock.measure { _ = entries == copy }
        let matcher = clock.measure { _ = ShortcutMatcher(entries: entries, isCaseSensitive: true) }
        report("breakdown: fetch \(fetch), sort by uuidString \(byString), sort by UUID \(byUUID), entries \(build), compare \(compare), matcher \(matcher)")
    }

    @Test func sortingAndConflicts() throws {
        try makeLibrary(5_000)
        let model = LibraryModel(store: SnippetStore(context: container.mainContext))
        let records = model.library.records
        let clock = ContinuousClock()
        let sorting = clock.measure { _ = SnippetSort.name.sorted(records, ascending: true) }
        let conflicts = clock.measure { _ = model.conflictingIDs(defaultTrigger: .space, isCaseSensitive: true) }
        let counts = clock.measure { _ = SidebarCounts(records) }
        let snippets = try container.mainContext.fetch(FetchDescriptor<Snippet>())
        let edit = clock.measure {
            for (index, snippet) in snippets.prefix(20).enumerated() {
                snippet.content = "Edited \(index)"
                try? container.mainContext.save()
                _ = model.visibleRecords(in: .all, matching: SearchQuery(""), pinned: [], sort: .name, ascending: true)
                _ = model.conflictingIDs(defaultTrigger: .space, isCaseSensitive: true)
                _ = model.sidebarCounts()
            }
        } / 20
        report("window: sort by name \(sorting), conflicts \(conflicts), counts \(counts); after each edit (save + list + conflicts + counts) \(edit) with 5,000 snippets")
    }
}
