import AppKit
import Carbon.HIToolbox
import Foundation
import MaclovingOnboarding
import SwiftData
import Testing
import TypioCore
@testable import Typio

@MainActor
@Suite("Library import and export")
struct LibraryTransferServiceTests {
    let container = TestContainers.make()

    func makeService() -> LibraryTransferService {
        LibraryTransferService(store: SnippetStore(context: container.mainContext))
    }

    @Test func exportedLibraryImportsIntoAnEmptyOne() throws {
        let source = makeService()
        let work = source.store.createGroup(named: "Work")
        let email = source.store.createSnippet(in: work)
        email.name = "Work Email"
        email.shortcut = "/email"
        email.content = "hello@example.com"
        email.triggerOverride = .space
        let trashed = source.store.createSnippet(in: nil)
        trashed.shortcut = "/gone"
        source.store.moveToTrash([trashed])

        let data = try source.exportData()
        let destination = LibraryTransferService(store: SnippetStore(context: TestContainers.make().mainContext))
        let summary = destination.importLibrary(try LibraryImport.read(data))

        #expect(summary.importedSnippets == 1)   // the trashed snippet isn't exported
        #expect(summary.createdGroups == 1)
        let imported = try #require(destination.store.snippet(withID: email.id))
        #expect(imported.content == "hello@example.com")
        #expect(imported.triggerOverride == .space)
        #expect(imported.group?.name == "Work")
    }

    @Test func importingTwiceChangesNothing() throws {
        let service = makeService()
        let snippet = service.store.createSnippet(in: nil)
        snippet.shortcut = "/a1"
        let library = service.portableLibrary()

        let summary = service.importLibrary(library)
        #expect(summary.importedSnippets == 0)
        #expect(summary.skippedSnippets == 1)
    }

    @Test func groupsMatchByName() throws {
        let service = makeService()
        let existing = service.store.createGroup(named: "Work")
        let foreignGroup = PortableLibrary.Group(id: UUID(), name: "work", sortOrder: 0)
        let library = PortableLibrary(groups: [foreignGroup], snippets: [
            .init(id: UUID(), name: "Meeting", shortcut: "/meet", content: "link", groupID: foreignGroup.id),
        ])

        let summary = service.importLibrary(library)
        #expect(summary.createdGroups == 0)
        #expect(existing.snippets?.count == 1)
    }

    @Test func importReportsShortcutConflicts() {
        let service = makeService()
        let mine = service.store.createSnippet(in: nil)
        mine.shortcut = "/sig"
        let library = PortableLibrary(groups: [], snippets: [
            .init(id: UUID(), name: "Their Signature", shortcut: "/sig", content: "Sam"),
        ])
        #expect(service.importLibrary(library).conflictingShortcuts == 1)
    }

    @Test func exportingSelectedSnippetsIncludesOnlyTheirGroups() {
        let service = makeService()
        let work = service.store.createGroup(named: "Work")
        _ = service.store.createGroup(named: "Personal")
        let snippet = service.store.createSnippet(in: work)
        let library = service.portableLibrary(for: [snippet])
        #expect(library.snippets.map(\.id) == [snippet.id])
        #expect(library.groups.map(\.name) == ["Work"])
    }

    @Test func resetEmptiesTheLibrary() throws {
        let service = makeService()
        _ = service.store.createGroup(named: "Work")
        _ = service.store.createSnippet(in: nil)
        container.mainContext.insert(AppExclusion(bundleIdentifier: "com.example", displayName: "Example"))

        service.resetLibrary()

        #expect(try container.mainContext.fetchCount(FetchDescriptor<Snippet>()) == 0)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<SnippetGroup>()) == 0)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<AppExclusion>()) == 0)
    }
}

@MainActor
@Suite("Global shortcuts")
struct HotKeyTests {
    @Test func quickSearchDefaultsToOptionSpace() {
        let hotKey = HotKeyAction.quickSearch.defaultHotKey
        #expect(hotKey == HotKey(keyCode: kVK_Space, modifiers: .option))
        #expect(hotKey?.displayString == "⌥Space")
        #expect(hotKey?.carbonModifiers == UInt32(optionKey))
    }

    @Test func clearedShortcutsStayCleared() {
        let action = HotKeyAction.quickSearch
        let key = "hotKey.\(action.rawValue)"
        let saved = UserDefaults.standard.data(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }

        action.hotKey = nil
        #expect(action.hotKey == nil)
        UserDefaults.standard.removeObject(forKey: key)
        #expect(action.hotKey == action.defaultHotKey)
    }

    @Test func globalShortcutsNeedAModifier() {
        #expect(!HotKey(keyCode: kVK_ANSI_K, modifiers: []).isValidGlobalShortcut)
        #expect(!HotKey(keyCode: kVK_ANSI_K, modifiers: .shift).isValidGlobalShortcut)
        #expect(HotKey(keyCode: kVK_ANSI_K, modifiers: [.command, .shift]).isValidGlobalShortcut)
        #expect(HotKey(keyCode: kVK_F6, modifiers: []).isValidGlobalShortcut)
    }

    @Test func displayOrderMatchesMacMenus() {
        let hotKey = HotKey(keyCode: kVK_Space, modifiers: [.command, .shift, .option, .control])
        #expect(hotKey.displayString.hasPrefix("⌃⌥⇧⌘"))
    }
}

@MainActor
@Suite("Quick Search")
struct QuickSearchModelTests {
    let container = TestContainers.make()

    func snippets() -> [Snippet] {
        let store = SnippetStore(context: container.mainContext)
        let zebra = store.createSnippet(in: nil)
        zebra.name = "Zebra"
        zebra.shortcut = "/z"
        let recent = store.createSnippet(in: nil)
        recent.name = "Recent"
        recent.shortcut = "/r"
        recent.lastUsedAt = .now
        let favorite = store.createSnippet(in: nil)
        favorite.name = "Favorite"
        favorite.shortcut = "/f"
        favorite.isFavorite = true
        let trashed = store.createSnippet(in: nil)
        trashed.name = "Trashed"
        trashed.trashedAt = .now
        return [zebra, recent, favorite, trashed]
    }

    @Test func suggestsFavoritesThenRecentThenEverythingElse() {
        let model = QuickSearchModel()
        model.load(snippets().map(SnippetRecord.init), library: LibraryIndex(context: container.mainContext))
        #expect(model.results.map(\.name) == ["Favorite", "Recent", "Zebra"])
        #expect(model.selection == model.results.first?.id)
    }

    @Test func searchingNarrowsAndKeepsASelection() {
        let model = QuickSearchModel()
        model.load(snippets().map(SnippetRecord.init), library: LibraryIndex(context: container.mainContext))
        model.query = "zeb"
        #expect(model.results.map(\.name) == ["Zebra"])
        #expect(model.selection == model.results.first?.id)
    }

    @Test func selectionMovesWithinBounds() {
        let model = QuickSearchModel()
        model.load(snippets().map(SnippetRecord.init), library: LibraryIndex(context: container.mainContext))
        model.moveSelection(by: -1)
        #expect(model.selection == model.results[0].id)
        model.moveSelection(by: 5)
        #expect(model.selection == model.results.last?.id)
    }
}

@MainActor
@Suite("Onboarding")
struct OnboardingTests {
    private func makeCoordinator() -> AppCoordinator {
        let container = TestContainers.make()
        let model = LibraryModel(store: SnippetStore(context: container.mainContext))
        let expansion = ExpansionService(container: container)
        return AppCoordinator(
            libraryModel: model,
            expansion: expansion,
            quickSearch: QuickSearchController(container: container, expansion: expansion),
            browser: SnippetBrowserController(container: container, expansion: expansion, library: model.library)
        )
    }

    private func withOnboardingFlag(_ body: () -> Void) {
        let key = SettingsKey.hasCompletedOnboarding
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        body()
    }

    @Test func showsForAnEmptyLibrary() {
        withOnboardingFlag {
            let coordinator = makeCoordinator()
            var finish: ((OnboardingOutcome) -> Void)?
            coordinator.presentOnboarding = { _, onFinish in finish = onFinish }
            coordinator.showOnboardingIfNeeded(librarySize: 0)
            #expect(finish != nil)
            #expect(!UserDefaults.standard.bool(forKey: SettingsKey.hasCompletedOnboarding))
            finish?(.skipped)
            #expect(UserDefaults.standard.bool(forKey: SettingsKey.hasCompletedOnboarding))
        }
    }

    @Test func existingLibrariesSkipIt() {
        withOnboardingFlag {
            let coordinator = makeCoordinator()
            var didPresent = false
            coordinator.presentOnboarding = { _, _ in didPresent = true }
            coordinator.showOnboardingIfNeeded(librarySize: 12)
            #expect(!didPresent)
            #expect(UserDefaults.standard.bool(forKey: SettingsKey.hasCompletedOnboarding))
        }
    }
}

@MainActor
@Suite("Snippet browser")
struct SnippetBrowserModelTests {
    let container = TestContainers.make()

    func loaded() throws -> (SnippetBrowserModel, LibraryIndex) {
        let store = SnippetStore(context: container.mainContext)
        let work = store.createGroup(named: "Work")
        let home = store.createGroup(named: "Home")
        for (name, group) in [("Zoom Link", work), ("Address", home), ("Agenda", work), ("Loose", nil)] as [(String, SnippetGroup?)] {
            let snippet = store.createSnippet(in: group)
            snippet.name = name
            snippet.content = "\(name) text"
        }
        let trashed = store.createSnippet(in: work)
        trashed.name = "Gone"
        store.save()
        store.moveToTrash([trashed])

        let library = LibraryIndex(context: container.mainContext)
        let model = SnippetBrowserModel()
        model.load(library.records, groups: store.groups().map { (id: $0.id, name: $0.name) }, library: library)
        return (model, library)
    }

    @Test func groupsFollowTheSidebarWithUngroupedLast() throws {
        let (model, _) = try loaded()
        #expect(model.sections.map(\.title) == ["Work", "Home", "No Group"])
        #expect(model.sections.first?.snippets.map(\.name) == ["Agenda", "Zoom Link"])
        #expect(model.count == 4, "The Trash isn't shown")
        #expect(model.selected?.name == "Agenda")
    }

    @Test func filteringKeepsGroupsAndSelection() throws {
        let (model, _) = try loaded()
        model.query = "zoom"
        #expect(model.sections.map(\.title) == ["Work"])
        #expect(model.selected?.name == "Zoom Link")
        model.query = "nothing like this"
        #expect(model.sections.isEmpty)
        #expect(model.selected == nil)
    }

    @Test func arrowsMoveAcrossGroups() throws {
        let (model, _) = try loaded()
        model.moveSelection(by: 2)
        #expect(model.selected?.name == "Address")
        model.moveSelection(by: 10)
        #expect(model.selected?.name == "Loose")
        model.moveSelection(by: -10)
        #expect(model.selected?.name == "Agenda")
    }
}
