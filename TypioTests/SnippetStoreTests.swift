import Foundation
import SwiftData
import Testing
import TypioCore
@testable import Typio

@MainActor
@Suite("Snippet store")
struct SnippetStoreTests {
    let container = TestContainers.make()
    let undoManager = UndoManager()

    /// Tests turn off `groupsByEvent` (there's no run loop event to group by),
    /// so every registration must happen inside an explicit undo group.
    func makeStore() -> SnippetStore {
        let store = SnippetStore(context: container.mainContext)
        store.undoManager = undoManager
        return store
    }

    @Test func createdSnippetsStartBlankAndEnabled() {
        let snippet = makeStore().createSnippet(in: nil)
        #expect(snippet.isBlank)
        #expect(snippet.isEnabled)
        #expect(!snippet.isInTrash)
        #expect(snippet.kind == .plainText)
    }

    @Test func duplicateCopiesContentButNotShortcut() {
        let store = makeStore()
        let group = store.createGroup(named: "Work")
        let original = store.createSnippet(in: group)
        original.name = "Work Email"
        original.shortcut = "/email"
        original.content = "hello@example.com"
        original.triggerOverride = .space

        let copy = try! #require(store.duplicate([original]).first)
        #expect(copy.id != original.id)
        #expect(copy.name == "Work Email Copy")
        #expect(copy.shortcut.isEmpty)
        #expect(copy.content == original.content)
        #expect(copy.group?.id == group.id)
        #expect(copy.triggerOverride == .space)
    }

    @Test func trashAndRestoreAreUndoable() {
        let store = makeStore()
        let snippet = store.createSnippet(in: nil)
        undoManager.groupsByEvent = false

        undoManager.beginUndoGrouping()
        store.moveToTrash([snippet])
        undoManager.endUndoGrouping()
        #expect(snippet.isInTrash)

        undoManager.undo()
        #expect(!snippet.isInTrash)

        undoManager.redo()
        #expect(snippet.isInTrash)
    }

    @Test func moveToGroupIsUndoable() {
        let store = makeStore()
        let personal = store.createGroup(named: "Personal")
        let work = store.createGroup(named: "Work")
        let snippet = store.createSnippet(in: personal)
        undoManager.groupsByEvent = false

        undoManager.beginUndoGrouping()
        store.move([snippet], to: work)
        undoManager.endUndoGrouping()
        #expect(snippet.group?.id == work.id)

        undoManager.undo()
        #expect(snippet.group?.id == personal.id)
    }

    @Test func emptyTrashDeletesOnlyTrashedSnippets() throws {
        let store = makeStore()
        let keep = store.createSnippet(in: nil)
        let remove = store.createSnippet(in: nil)
        store.moveToTrash([remove])

        store.emptyTrash()

        let remaining = try container.mainContext.fetch(FetchDescriptor<Snippet>())
        #expect(remaining.map(\.id) == [keep.id])
    }

    @Test func deletingAGroupKeepsItsSnippets() throws {
        let store = makeStore()
        let group = store.createGroup(named: "Work")
        let snippet = store.createSnippet(in: group)
        try container.mainContext.save()

        store.delete(group)

        #expect(store.groups().isEmpty)
        #expect(store.snippet(withID: snippet.id) != nil)
        #expect(snippet.group == nil)
    }

    @Test func newGroupsGetUniqueNamesAndAppendToTheEnd() {
        let store = makeStore()
        let first = store.createGroup()
        let second = store.createGroup()
        #expect(first.name == "New Group")
        #expect(second.name == "New Group 2")
        #expect(second.sortOrder > first.sortOrder)
    }

    @Test func reorderingGroupsRewritesSortOrder() {
        let store = makeStore()
        let a = store.createGroup(named: "A")
        let b = store.createGroup(named: "B")
        let c = store.createGroup(named: "C")

        store.moveGroups(fromOffsets: [2], toOffset: 0)

        #expect(store.groups().map(\.name) == ["C", "A", "B"])
        #expect([c, a, b].map(\.sortOrder) == [0, 1, 2])
    }

    @Test func renamingIgnoresBlankNames() {
        let store = makeStore()
        let group = store.createGroup(named: "Work")
        store.rename(group, to: "   ")
        #expect(group.name == "Work")
        store.rename(group, to: "  Clients ")
        #expect(group.name == "Clients")
    }
}
