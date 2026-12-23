import Foundation
import SwiftData
import Testing
@testable import Typio

@MainActor
@Suite("Snippet drafts")
struct SnippetDraftTests {
    let container = TestContainers.make()

    func makeModel() -> LibraryModel {
        LibraryModel(store: SnippetStore(context: container.mainContext))
    }

    @Test func typingDoesNotTouchTheModelUntilCommitted() {
        let snippet = makeModel().store.createSnippet(in: nil)
        let draft = SnippetDraft(snippet: snippet)

        draft.name = "Work Email"
        draft.content = "hello@example.com"
        #expect(snippet.name.isEmpty)

        draft.commit()
        #expect(snippet.name == "Work Email")
        #expect(snippet.content == "hello@example.com")
    }

    @Test func draftCommitsAfterAPause() async throws {
        let snippet = makeModel().store.createSnippet(in: nil)
        let draft = SnippetDraft(snippet: snippet)

        draft.shortcut = "/email"
        #expect(snippet.shortcut.isEmpty)
        // Wait for the commit rather than a fixed time: with every suite running
        // in parallel on a busy Mac, the main actor can be stalled for many seconds.
        let deadline = ContinuousClock.now + SnippetDraft.commitDelay + .seconds(30)
        while snippet.shortcut.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(snippet.shortcut == "/email")
    }

    @Test func commitOnlyTouchesChangedSnippets() {
        let snippet = makeModel().store.createSnippet(in: nil)
        let before = snippet.updatedAt
        SnippetDraft(snippet: snippet).commit()
        #expect(snippet.updatedAt == before)
    }

    @Test func changingSelectionCommitsTheDraft() throws {
        let model = makeModel()
        let first = model.store.createSnippet(in: nil)
        first.name = "First"
        let second = model.store.createSnippet(in: nil)
        second.name = "Second"
        model.snippetSelection = [first.id]

        model.draft(for: first).content = "Typed just now"
        model.snippetSelection = [second.id]

        #expect(first.content == "Typed just now")
    }

    @Test func newSnippetNamedJustBeforeSwitchingAwayIsKept() throws {
        let model = makeModel()
        let other = model.store.createSnippet(in: nil)
        other.name = "Other"

        model.newSnippet()
        let created = try #require(model.snippetSelection.first.flatMap(model.store.snippet(withID:)))
        model.draft(for: created).name = "Quick"
        model.snippetSelection = [other.id]

        #expect(model.store.snippet(withID: created.id)?.name == "Quick")
    }

    @Test func actionsSeeUncommittedText() throws {
        let model = makeModel()
        let snippet = model.store.createSnippet(in: nil)
        snippet.name = "Original"
        model.snippetSelection = [snippet.id]

        model.draft(for: snippet).name = "Renamed"
        model.duplicate()

        let copy = try #require(model.snippetSelection.first.flatMap(model.store.snippet(withID:)))
        #expect(copy.name == "Renamed Copy")
    }
}

@MainActor
@Suite("Shortcut prefix")
struct ShortcutPrefixTests {
    let container = TestContainers.make()

    func makeDraft(shortcut: String = "") -> (Snippet, SnippetDraft) {
        let snippet = SnippetStore(context: container.mainContext).createSnippet(in: nil)
        snippet.shortcut = shortcut
        return (snippet, SnippetDraft(snippet: snippet))
    }

    @Test func emptyShortcutStartsWithThePrefix() {
        let (_, draft) = makeDraft()
        draft.beginShortcutEditing(prefix: ";")
        #expect(draft.shortcut == ";")
    }

    @Test func existingShortcutsAreLeftAlone() {
        let (_, draft) = makeDraft(shortcut: "/email")
        draft.beginShortcutEditing(prefix: ";")
        #expect(draft.shortcut == "/email")
    }

    @Test func noPrefixMeansAnEmptyField() {
        let (_, draft) = makeDraft()
        draft.beginShortcutEditing(prefix: "")
        #expect(draft.shortcut.isEmpty)
    }

    @Test func aLonePrefixIsNeverSaved() {
        let (snippet, draft) = makeDraft()
        draft.beginShortcutEditing(prefix: ";")
        draft.commit()
        #expect(snippet.shortcut.isEmpty)
        draft.endShortcutEditing()
        #expect(draft.shortcut.isEmpty)
    }

    @Test func typedShortcutsKeepThePrefix() {
        let (snippet, draft) = makeDraft()
        draft.beginShortcutEditing(prefix: ";")
        draft.shortcut += "email"
        draft.endShortcutEditing()
        draft.commit()
        #expect(snippet.shortcut == ";email")
    }

    @Test func deletingThePrefixKeepsTheFieldEmpty() {
        let (snippet, draft) = makeDraft()
        draft.beginShortcutEditing(prefix: ";")
        draft.shortcut = ""
        draft.endShortcutEditing()
        draft.commit()
        #expect(draft.shortcut.isEmpty)
        #expect(snippet.shortcut.isEmpty)
    }
}
