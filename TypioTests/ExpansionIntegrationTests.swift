import Carbon.HIToolbox
import CoreGraphics
import Foundation
import SwiftData
import Testing
import TypioCore
@testable import Typio

@Suite("Key event translation")
struct KeyEventTranslatorTests {
    private func event(_ keyCode: Int, text: String? = nil, flags: CGEventFlags = []) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(keyCode), keyDown: true)!
        event.flags = flags
        if let text {
            let units = Array(text.utf16)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        return event
    }

    @Test func delimitersAreRecognizedByKey() {
        #expect(KeyEventTranslator.input(for: event(kVK_Space, text: " ")) == .space)
        #expect(KeyEventTranslator.input(for: event(kVK_Return, text: "\r")) == .return)
        #expect(KeyEventTranslator.input(for: event(kVK_ANSI_KeypadEnter, text: "\u{3}")) == .return)
        #expect(KeyEventTranslator.input(for: event(kVK_Tab, text: "\t")) == .tab)
    }

    @Test func typingProducesText() {
        #expect(KeyEventTranslator.input(for: event(kVK_ANSI_A, text: "a")) == .text("a"))
        #expect(KeyEventTranslator.input(for: event(kVK_ANSI_A, text: "A", flags: .maskShift)) == .text("A"))
        #expect(KeyEventTranslator.input(for: event(kVK_ANSI_E, text: "é", flags: .maskAlternate)) == .text("é"))
    }

    @Test func backspaceEditsButOptionBackspaceResets() {
        #expect(KeyEventTranslator.input(for: event(kVK_Delete)) == .backspace)
        #expect(KeyEventTranslator.input(for: event(kVK_Delete, flags: .maskAlternate)) == .reset)
    }

    @Test func commandsAndNavigationReset() {
        #expect(KeyEventTranslator.input(for: event(kVK_ANSI_A, text: "a", flags: .maskCommand)) == .reset)
        #expect(KeyEventTranslator.input(for: event(kVK_ANSI_A, text: "a", flags: .maskControl)) == .reset)
        for key in [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Home, kVK_End,
                    kVK_PageUp, kVK_PageDown, kVK_Escape, kVK_ForwardDelete, kVK_F5] {
            #expect(KeyEventTranslator.input(for: event(key)) == .reset)
        }
        #expect(KeyEventTranslator.input(for: event(kVK_Return, flags: .maskShift)) == .reset)
        #expect(KeyEventTranslator.input(for: event(kVK_Tab, flags: .maskShift)) == .reset)
    }

    @Test func deadKeysProduceNoText() {
        let deadKey = event(kVK_ANSI_E, text: "", flags: .maskAlternate)
        #expect(KeyEventTranslator.input(for: deadKey) == .text(""))
    }

    @Test func typiosOwnEventsAreRecognized() {
        let source = CGEventSource(stateID: .privateState)
        source?.userData = SyntheticKeyboard.marker
        let synthetic = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: true)!
        #expect(SyntheticKeyboard.isSynthetic(synthetic))
        #expect(!SyntheticKeyboard.isSynthetic(event(kVK_Delete)))
    }
}

@Suite("Insertion policy")
struct InsertionPolicyTests {
    @Test func nativeAppsUseAccessibility() {
        #expect(TextInjector.allowsAccessibility("com.apple.TextEdit"))
        #expect(TextInjector.allowsAccessibility("com.apple.Notes"))
        #expect(TextInjector.allowsAccessibility(nil))
    }

    @Test func browsersElectronAndTerminalsPaste() {
        for identifier in ["com.apple.Safari", "com.google.Chrome", "com.tinyspeck.slackmacgap",
                           "com.microsoft.VSCode", "com.apple.Terminal", "com.googlecode.iterm2", "org.mozilla.firefox"] {
            #expect(!TextInjector.allowsAccessibility(identifier), "\(identifier) should paste")
        }
    }
}

@MainActor
@Suite("Expansion index")
struct ExpansionIndexTests {
    let container = TestContainers.make()

    @Test func onlyLiveEnabledSnippetsWithShortcutsExpand() {
        let store = SnippetStore(context: container.mainContext)
        let live = store.createSnippet(in: nil)
        live.shortcut = "/live"
        let disabled = store.createSnippet(in: nil)
        disabled.shortcut = "/off"
        disabled.isEnabled = false
        let trashed = store.createSnippet(in: nil)
        trashed.shortcut = "/gone"
        trashed.trashedAt = .now
        let blank = store.createSnippet(in: nil)
        blank.content = "no shortcut"

        let entries = ExpansionService.expansionEntries(for: [live, disabled, trashed, blank], defaultTrigger: .immediate)
        #expect(entries.map(\.shortcut) == ["/live"])
    }

    @Test func snippetTriggerOverridesTheDefault() {
        let store = SnippetStore(context: container.mainContext)
        let followsDefault = store.createSnippet(in: nil)
        followsDefault.shortcut = "/a"
        let overridden = store.createSnippet(in: nil)
        overridden.shortcut = "/b"
        overridden.triggerOverride = .tab

        let triggers = Dictionary(uniqueKeysWithValues: ExpansionService
            .expansionEntries(for: [followsDefault, overridden], defaultTrigger: .space)
            .map { ($0.shortcut, $0.trigger) })
        #expect(triggers == ["/a": .space, "/b": .tab])
    }
}

@MainActor
@Suite("Incremental expansion index")
struct IncrementalIndexTests {
    let container = TestContainers.make()
    var context: ModelContext { container.mainContext }

    func makeService() -> ExpansionService {
        let service = ExpansionService(container: container)
        service.startIndexing()
        return service
    }

    /// The index a full reload would build, to compare incremental updates against.
    func reloaded(_ service: ExpansionService) -> Set<String> {
        service.rebuildIndex()
        return shortcuts(service)
    }

    func shortcuts(_ service: ExpansionService) -> Set<String> {
        Set(service.indexedEntries.values.map(\.shortcut))
    }

    @Test func savesThatDontAffectExpansionDontReload() throws {
        let snippet = Snippet(name: "Email", shortcut: ";email", content: "hello@example.com")
        context.insert(snippet)
        try context.save()
        let service = makeService()
        let rebuilds = service.fullRebuildCount

        snippet.usageCount += 1
        snippet.lastUsedAt = .now
        snippet.notes = "work"
        snippet.isFavorite = true
        try context.save()

        #expect(service.fullRebuildCount == rebuilds)
        #expect(shortcuts(service) == [";email"])
    }

    @Test func editsInsertsAndDeletesApplyWithoutReloading() throws {
        let kept = Snippet(name: "Kept", shortcut: ";kept", content: "kept")
        let removed = Snippet(name: "Removed", shortcut: ";gone", content: "gone")
        [kept, removed].forEach(context.insert)
        try context.save()
        let service = makeService()
        let rebuilds = service.fullRebuildCount

        kept.shortcut = ";renamed"
        kept.content = "new text"
        try context.save()
        #expect(shortcuts(service) == [";renamed", ";gone"])
        #expect(service.indexedEntries.values.first { $0.shortcut == ";renamed" }?.content == "new text")

        let added = Snippet(name: "Added", shortcut: ";new", content: "new")
        context.insert(added)
        try context.save()
        #expect(shortcuts(service) == [";renamed", ";gone", ";new"])

        context.delete(removed)
        try context.save()
        #expect(shortcuts(service) == [";renamed", ";new"])

        added.isEnabled = false
        kept.trashedAt = .now
        try context.save()
        #expect(shortcuts(service).isEmpty)

        added.isEnabled = true
        added.triggerOverride = .tab
        try context.save()
        #expect(service.indexedEntries.values.map(\.trigger) == [.tab])

        #expect(service.fullRebuildCount == rebuilds)
        #expect(shortcuts(service) == reloaded(service))
    }

    @Test func largeChangesReloadEverything() throws {
        let service = makeService()
        let rebuilds = service.fullRebuildCount
        for number in 0..<250 {
            context.insert(Snippet(name: "N\(number)", shortcut: ";n\(number)", content: "\(number)"))
        }
        try context.save()
        #expect(service.fullRebuildCount == rebuilds + 1)
        #expect(service.indexedEntries.count == 250)
    }

    @Test func savesFromOtherLibrariesAreIgnored() throws {
        let service = makeService()
        let other = TestContainers.make()
        other.mainContext.insert(Snippet(name: "Elsewhere", shortcut: ";else", content: "x"))
        try other.mainContext.save()
        #expect(shortcuts(service).isEmpty)
    }
}
