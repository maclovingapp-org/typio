import Foundation
import SwiftData
import Testing
import TypioCore
@testable import Typio

@MainActor
@Suite("Library model")
struct LibraryModelTests {
    let container = TestContainers.make()

    func makeModel() -> LibraryModel {
        LibraryModel(store: SnippetStore(context: container.mainContext))
    }

    func allSnippets() throws -> [Snippet] {
        try container.mainContext.fetch(FetchDescriptor<Snippet>())
    }

    /// Mimics the list view reporting what it shows.
    func refreshVisible(_ model: LibraryModel) throws {
        let visible = model.visibleRecords(
            in: model.sidebarSelection,
            matching: SearchQuery(model.searchText),
            pinned: model.pinnedSnippetIDs,
            sort: .name,
            ascending: true
        )
        model.visibleSnippetsDidChange(visible.map(\.id))
    }

    @Test func newSnippetIsSelectedAndFocusesName() throws {
        let model = makeModel()
        model.newSnippet()

        let snippet = try #require(try allSnippets().first)
        #expect(model.snippetSelection == [snippet.id])
        #expect(model.editorFocusRequest == .init(snippetID: snippet.id, field: .name))
    }

    @Test func newSnippetInAGroupBelongsToIt() throws {
        let model = makeModel()
        let group = model.store.createGroup(named: "Work")
        model.sidebarSelection = .group(group.id)
        model.newSnippet()

        #expect(try allSnippets().first?.group?.id == group.id)
    }

    @Test func newSnippetFromTrashSwitchesToAllSnippets() {
        let model = makeModel()
        model.sidebarSelection = .trash
        model.newSnippet()
        #expect(model.sidebarSelection == .all)
    }

    @Test func untouchedNewSnippetIsDiscardedWhenDeselected() throws {
        let model = makeModel()
        let existing = model.store.createSnippet(in: nil)
        existing.name = "Existing"

        model.newSnippet()
        #expect(try allSnippets().count == 2)

        model.snippetSelection = [existing.id]
        #expect(try allSnippets().map(\.id) == [existing.id])
    }

    @Test func editedNewSnippetIsKept() throws {
        let model = makeModel()
        model.newSnippet()
        let snippet = try #require(try allSnippets().first)
        snippet.name = "Keep me"

        model.snippetSelection = []
        #expect(try allSnippets().count == 1)
    }

    @Test func deletingSelectsTheNextSnippet() throws {
        let model = makeModel()
        let names = ["A", "B", "C"]
        let snippets = names.map { name in
            let snippet = model.store.createSnippet(in: nil)
            snippet.name = name
            return snippet
        }
        try refreshVisible(model)
        model.snippetSelection = [snippets[1].id]

        model.delete()

        #expect(snippets[1].isInTrash)
        #expect(model.snippetSelection == [snippets[2].id])
    }

    @Test func deletingInTrashAsksForConfirmation() throws {
        let model = makeModel()
        let snippet = model.store.createSnippet(in: nil)
        snippet.name = "Old"
        model.store.moveToTrash([snippet])
        model.sidebarSelection = .trash
        try refreshVisible(model)
        model.snippetSelection = [snippet.id]

        model.delete()
        #expect(model.snippetsPendingDeletion == [snippet.id])
        #expect(try allSnippets().count == 1)

        model.confirmPermanentDeletion()
        #expect(try allSnippets().isEmpty)
    }

    @Test func switchingSectionsSelectsTheFirstSnippet() throws {
        let model = makeModel()
        let group = model.store.createGroup(named: "Work")
        let inGroup = model.store.createSnippet(in: group)
        inGroup.name = "Grouped"
        let loose = model.store.createSnippet(in: nil)
        loose.name = "Loose"

        model.sidebarSelection = .group(group.id)
        try refreshVisible(model)
        #expect(model.snippetSelection == [inGroup.id])
    }

    @Test func editedSnippetStaysVisibleWhileItStopsMatchingSearch() throws {
        let model = makeModel()
        let snippet = model.store.createSnippet(in: nil)
        // Edits reach the list when they're saved, as the editor's drafts do.
        snippet.name = "Work Email"
        model.store.save()
        model.searchText = "email"
        try refreshVisible(model)
        model.snippetSelection = [snippet.id]

        snippet.name = "Work"
        model.store.save()
        try refreshVisible(model)
        #expect(model.visibleSnippetIDs == [snippet.id])

        model.searchText = "emai"
        try refreshVisible(model)
        #expect(model.visibleSnippetIDs.isEmpty)
        #expect(model.snippetSelection.isEmpty)
    }

    @Test func droppingOnAGroupMovesSnippets() throws {
        let model = makeModel()
        let group = model.store.createGroup(named: "Work")
        let snippet = model.store.createSnippet(in: nil)

        model.drop([SnippetDragPayload(snippetIDs: [snippet.id], text: "")], on: .group(group.id))
        #expect(snippet.group?.id == group.id)

        model.drop([SnippetDragPayload(snippetIDs: [snippet.id], text: "")], on: .favorites)
        #expect(snippet.isFavorite)
    }

    @Test func sidebarItemsRoundTripThroughRawValues() {
        let items: [SidebarItem] = [.all, .favorites, .trash, .group(UUID())]
        for item in items {
            #expect(SidebarItem(rawValue: item.rawValue) == item)
        }
        #expect(SidebarItem(rawValue: "group:not-a-uuid") == nil)
    }
}

@MainActor
@Suite("Library index")
struct LibraryIndexTests {
    let container = TestContainers.make()
    var context: ModelContext { container.mainContext }

    func names(_ index: LibraryIndex) -> Set<String> { Set(index.records.map(\.name)) }

    /// A fresh index loaded from the store, to compare incremental results against.
    func reloaded() -> [SnippetRecord] { LibraryIndex(context: context).records }

    func matches(_ index: LibraryIndex, _ record: SnippetRecord, _ text: String) -> Bool {
        index.searchFields(for: record).matches(FoldedQuery(SearchQuery(text)))
    }

    @Test func savesApplyIncrementallyAndMatchAFreshLoad() throws {
        let kept = Snippet(name: "Kept", shortcut: ";kept", content: "kept")
        let removed = Snippet(name: "Removed", shortcut: ";gone")
        [kept, removed].forEach(context.insert)
        try context.save()
        let index = LibraryIndex(context: context)
        #expect(names(index) == ["Kept", "Removed"])
        let loads = index.loadCount

        kept.name = "Renamed"
        kept.isFavorite = true
        context.insert(Snippet(name: "Added"))
        context.delete(removed)
        try context.save()

        #expect(names(index) == ["Renamed", "Added"])
        #expect(index.records.first { $0.name == "Renamed" }?.isFavorite == true)
        #expect(index.loadCount == loads)
        #expect(index.records == reloaded())
    }

    @Test func usingASnippetDoesntRedrawTheWindow() throws {
        let snippet = Snippet(name: "Email", shortcut: ";email")
        context.insert(snippet)
        try context.save()
        let index = LibraryIndex(context: context)
        _ = index.records
        let list = index.listRevision, all = index.revision

        snippet.usageCount += 1
        snippet.lastUsedAt = .now
        try context.save()

        #expect(index.listRevision == list)
        #expect(index.revision == all + 1)
        #expect(index.recordsIncludingUsage.first?.lastUsedAt != nil)
    }

    @Test func searchFollowsEditsAndGroupRenames() throws {
        let group = SnippetGroup(name: "Office", sortOrder: 0)
        let snippet = Snippet(name: "Work Email", content: "hello@example.com", group: group)
        context.insert(group)
        context.insert(snippet)
        try context.save()
        let index = LibraryIndex(context: context)
        var record = try #require(index.records.first)
        #expect(matches(index, record, "example office"))

        snippet.content = "goodbye@sample.org"
        group.name = "Home"
        try context.save()
        record = try #require(index.records.first)
        #expect(!matches(index, record, "example"))
        #expect(matches(index, record, "sample home"))
        #expect(!matches(index, record, "office"))
    }

    @Test func deletingAGroupUngroupsItsSnippets() throws {
        let group = SnippetGroup(name: "Office", sortOrder: 0)
        context.insert(group)
        context.insert(Snippet(name: "Address", group: group))
        try context.save()
        let index = LibraryIndex(context: context)
        #expect(index.records.first?.groupID == group.id)

        context.delete(group)
        try context.save()
        #expect(index.records.first?.groupID == nil)
        #expect(index.records == reloaded())
    }

    @Test func accentsAndCaseDontMatter() throws {
        context.insert(Snippet(name: "Café Menu", shortcut: ";cafe", content: "Crème brûlée"))
        try context.save()
        let index = LibraryIndex(context: context)
        let record = try #require(index.records.first)
        #expect(matches(index, record, "CREME brulee"))
    }

    @Test func savesFromOtherLibrariesAreIgnored() throws {
        let index = LibraryIndex(context: context)
        #expect(index.records.isEmpty)
        let other = TestContainers.make()
        other.mainContext.insert(Snippet(name: "Elsewhere"))
        try other.mainContext.save()
        #expect(index.records.isEmpty)
    }

    @Test func newSnippetsAreSavedAndBlankOnesCleanedUp() throws {
        let store = SnippetStore(context: context)
        let index = LibraryIndex(context: context)
        _ = index.records
        let blank = store.createSnippet(in: nil)
        #expect(index.records.map(\.id) == [blank.id])
        store.discardBlankSnippets()
        #expect(index.records.isEmpty)
    }
}
