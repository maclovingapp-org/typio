import Foundation
import Testing
@testable import TypioCore

/// Drives an engine the way the key event layer does.
private struct Harness {
    var engine: ExpansionEngine

    init(_ entries: [ExpansionEntry], caseSensitive: Bool = true) {
        engine = ExpansionEngine(matcher: ShortcutMatcher(entries: entries, isCaseSensitive: caseSensitive))
    }

    /// Types text key by key and returns every expansion decision, in order.
    mutating func type(_ text: String) -> [EngineDecision] {
        var decisions: [EngineDecision] = []
        for character in text {
            let input: KeyInput = switch character {
            case " ": .space
            case "\n": .return
            case "\t": .tab
            default: .text(String(character))
            }
            let decision = engine.handle(input)
            if decision != .passThrough { decisions.append(decision) }
        }
        return decisions
    }

    mutating func press(_ input: KeyInput) -> EngineDecision {
        engine.handle(input)
    }

    /// Content of the snippets that expanded while typing `text`.
    mutating func expansions(typing text: String) -> [String] {
        type(text).map { decision in
            switch decision {
            case .expandAfterKeystroke(let match), .expandReplacingDelimiter(let match, _): match.entry.content
            case .passThrough: ""
            }
        }
    }
}

private func entry(_ shortcut: String, _ content: String, _ trigger: ExpansionTrigger = .immediate) -> ExpansionEntry {
    ExpansionEntry(id: UUID(), shortcut: shortcut, trigger: trigger, content: content)
}

@Suite("Expansion engine: immediate")
struct ImmediateExpansionTests {
    @Test func expandsAsSoonAsTheShortcutIsTyped() {
        var harness = Harness([entry("/email", "hello@example.com")])
        let decisions = harness.type("/email")
        #expect(decisions.count == 1)
        guard case .expandAfterKeystroke(let match) = decisions.first else {
            Issue.record("Expected an immediate expansion")
            return
        }
        #expect(match.typedText == "/email")
        #expect(match.typedLength == 6)
    }

    @Test func expandsMidSentence() {
        var harness = Harness([entry("/email", "hello@example.com")])
        #expect(harness.expansions(typing: "Write to /email") == ["hello@example.com"])
    }

    @Test func singleCharacterShortcutAfterSlash() {
        var harness = Harness([entry("/a", "Alpha")])
        #expect(harness.expansions(typing: "/a") == ["Alpha"])
        #expect(harness.expansions(typing: " a/a") == [])
    }

    @Test func requiresAWordBoundaryBeforeTheShortcut() {
        var harness = Harness([entry("/email", "hello@example.com")])
        #expect(harness.expansions(typing: "example.com/email") == [])
        #expect(harness.expansions(typing: " (/email") == ["hello@example.com"])
    }

    @Test func wordShortcutsDoNotFireInsideWords() {
        var harness = Harness([entry("addr", "1 Infinite Loop")])
        #expect(harness.expansions(typing: "headdr") == [])
        #expect(harness.expansions(typing: " addr") == ["1 Infinite Loop"])
    }

    @Test func slowAndFastTypingBehaveTheSame() {
        // The engine has no notion of time, so typing speed can't change the outcome.
        var harness = Harness([entry("/meet", "Here's the link")])
        let fast = harness.expansions(typing: "/meet")
        harness.engine.reset()
        var slow: [String] = []
        for character in "/meet" {
            slow += harness.expansions(typing: String(character))
        }
        #expect(fast == slow)
    }

    @Test func disabledOrMissingShortcutsNeverExpand() {
        var harness = Harness([])
        #expect(harness.expansions(typing: "/email ") == [])
    }
}

@Suite("Expansion engine: similar shortcuts")
struct SimilarShortcutTests {
    let email = entry("/email", "EMAIL", .space)
    let email1 = entry("/email1", "EMAIL ONE", .space)
    let emailTest = entry("/email-test", "EMAIL TEST", .space)

    @Test func delimitedShortcutsWithSharedPrefixesAreDistinct() {
        var harness = Harness([email, email1, emailTest])
        #expect(harness.expansions(typing: "/email ") == ["EMAIL"])
        #expect(harness.expansions(typing: "/email1 ") == ["EMAIL ONE"])
        #expect(harness.expansions(typing: "/email-test ") == ["EMAIL TEST"])
    }

    @Test func immediatePrefixWinsOverLongerShortcuts() {
        // The validator warns about this; the engine behaves predictably.
        var harness = Harness([entry("/email", "EMAIL"), email1])
        #expect(harness.expansions(typing: "/email1 ") == ["EMAIL"])
    }

    @Test func duplicateShortcutsAreNeverExpanded() {
        var harness = Harness([entry("/sig", "Alex"), entry("/sig", "Sam")])
        #expect(harness.expansions(typing: "/sig") == [])
    }

    @Test func shortcutsWithWhitespaceAreIgnored() {
        var harness = Harness([entry("/my email", "x")])
        #expect(harness.expansions(typing: "/my email") == [])
    }
}

@Suite("Expansion engine: triggers")
struct TriggerTests {
    @Test func spaceTriggerReplacesTheSpace() {
        var harness = Harness([entry("/thanks", "Thank you!", .space)])
        #expect(harness.type("/thanks") == [])
        let decision = harness.press(.space)
        guard case .expandReplacingDelimiter(let match, let delimiter) = decision else {
            Issue.record("Expected a delimiter expansion, got \(decision)")
            return
        }
        #expect(match.typedText == "/thanks")
        #expect(delimiter == .space)
        #expect(delimiter.text == " ")
    }

    @Test func returnAndTabTriggersResendTheirKey() {
        var harness = Harness([entry("/r", "R", .return), entry("/t", "T", .tab)])
        _ = harness.type("/r")
        if case .expandReplacingDelimiter(let match, let delimiter) = harness.press(.return) {
            #expect(match.entry.content == "R")
            #expect(delimiter == .return)
        } else {
            Issue.record("Return should trigger")
        }
        #expect(Delimiter.return.text == nil)
        _ = harness.type("/t")
        if case .expandReplacingDelimiter(_, let delimiter) = harness.press(.tab) {
            #expect(delimiter == .tab)
        } else {
            Issue.record("Tab should trigger")
        }
    }

    @Test func punctuationTrigger() {
        var harness = Harness([entry("/brb", "be right back", .punctuation)])
        let decisions = harness.type("/brb.")
        guard case .expandReplacingDelimiter(_, .punctuation(".")) = decisions.first else {
            Issue.record("Expected punctuation expansion, got \(decisions)")
            return
        }
    }

    @Test func wrongDelimiterDoesNotExpand() {
        var harness = Harness([entry("/thanks", "Thank you!", .space)])
        #expect(harness.expansions(typing: "/thanks\n") == [])
        #expect(harness.expansions(typing: "/thanks.") == [])
    }

    @Test func delimiterTriggerDoesNotFireWhileTyping() {
        var harness = Harness([entry("/meet", "link", .space)])
        #expect(harness.expansions(typing: "/meet") == [])
        #expect(harness.expansions(typing: " ") == ["link"])
    }

    @Test func shortcutContainingPunctuationStillMatchesImmediately() {
        var harness = Harness([entry(";;", "semicolons")])
        #expect(harness.expansions(typing: ";;") == ["semicolons"])
    }
}

@Suite("Expansion engine: editing and context")
struct EditingTests {
    @Test func backspaceCorrectsTheBuffer() {
        var harness = Harness([entry("/email", "EMAIL")])
        _ = harness.type("/emx")
        _ = harness.press(.backspace)
        #expect(harness.expansions(typing: "ail") == ["EMAIL"])
    }

    @Test func deletingPartOfTheShortcutPreventsExpansion() {
        var harness = Harness([entry("/email", "EMAIL", .space)])
        _ = harness.type("/email")
        _ = harness.press(.backspace)
        #expect(harness.expansions(typing: " ") == [])
    }

    @Test func backspaceOnAnEmptyBufferIsHarmless() {
        var harness = Harness([entry("/a", "A")])
        for _ in 0..<5 { _ = harness.press(.backspace) }
        #expect(harness.expansions(typing: "/a") == ["A"])
    }

    @Test func resetForgetsPartialShortcuts() {
        var harness = Harness([entry("/email", "EMAIL")])
        _ = harness.type("/em")
        _ = harness.press(.reset)   // a click, an arrow key, switching apps
        #expect(harness.expansions(typing: "ail") == [])
    }

    @Test func expansionsDoNotChainIntoTheNextShortcut() {
        // After "hello@example.com" the caret follows "m", so "/email" typed
        // straight after isn't on a word boundary.
        var harness = Harness([entry("/email", "hello@example.com")])
        #expect(harness.expansions(typing: "/email/email") == ["hello@example.com"])
    }

    @Test func expansionEndingInSpaceAllowsAnotherShortcut() {
        var harness = Harness([entry("/hi", "Hi ")])
        #expect(harness.expansions(typing: "/hi/hi") == ["Hi ", "Hi "])
    }

    @Test func bufferStaysBoundedByTheLongestShortcut() {
        var harness = Harness([entry("/email", "EMAIL")])
        _ = harness.type(String(repeating: "x", count: 10_000))
        #expect(harness.engine.buffer.count <= "/email".count + 1)
    }

    @Test func whitespaceClearsEverythingButTheBoundary() {
        var harness = Harness([entry("/email", "EMAIL")])
        _ = harness.type("secret words ")
        #expect(harness.engine.buffer == [" "])
    }

    @Test func updatingShortcutsClearsTheBuffer() {
        var harness = Harness([])
        _ = harness.type("/ema")
        harness.engine.update(matcher: ShortcutMatcher(entries: [entry("/email", "EMAIL")], isCaseSensitive: true))
        #expect(harness.expansions(typing: "il") == [])
    }

    @Test func controlCharactersResetInsteadOfCounting() {
        var harness = Harness([entry("/email", "EMAIL")])
        _ = harness.type("/em")
        _ = harness.press(.text("\u{1B}"))
        #expect(harness.expansions(typing: "ail") == [])
    }
}

@Suite("Expansion engine: text")
struct TextExpansionTests {
    @Test func unicodeAndEmojiShortcuts() {
        var harness = Harness([entry(":party🎉", "🥳"), entry("/café", "Café Luna"), entry("/ありがとう", "ありがとうございます")])
        #expect(harness.expansions(typing: ":party🎉") == ["🥳"])
        #expect(harness.expansions(typing: " /café") == ["Café Luna"])
        #expect(harness.expansions(typing: " /ありがとう") == ["ありがとうございます"])
    }

    @Test func emojiCountsAsOneCharacterToDelete() throws {
        var harness = Harness([entry(":👍🏽", "thumbs up")])
        let decision = try #require(harness.type(":👍🏽").first)
        guard case .expandAfterKeystroke(let match) = decision else {
            Issue.record("Expected expansion")
            return
        }
        #expect(match.typedLength == 2)
    }

    @Test func caseInsensitiveMatchingKeepsWhatWasTyped() throws {
        var harness = Harness([entry("/email", "EMAIL")], caseSensitive: false)
        let decision = try #require(harness.type("/EMail").first)
        guard case .expandAfterKeystroke(let match) = decision else {
            Issue.record("Expected expansion")
            return
        }
        #expect(match.typedText == "/EMail")
    }

    @Test func caseSensitiveMatchingIsExact() {
        var harness = Harness([entry("/email", "EMAIL")], caseSensitive: true)
        #expect(harness.expansions(typing: "/Email") == [])
    }

    @Test func multilineAndLongContentPassThroughUnchanged() throws {
        let long = String(repeating: "Line of text\n", count: 2_000)
        var harness = Harness([entry("/long", long)])
        #expect(harness.expansions(typing: "/long") == [long])
    }

    @Test func multiCharacterTextEventsAreHandled() {
        // Some input methods deliver several characters in one event.
        var harness = Harness([entry("/email", "EMAIL")])
        #expect(harness.press(.text("/em")) == .passThrough)
        if case .expandAfterKeystroke = harness.press(.text("ail")) {} else {
            Issue.record("Expected expansion after a multi-character event")
        }
    }
}

@Suite("Expansion engine: speed")
struct ExpansionEngineSpeedTests {
    /// Every keystroke on the Mac passes through the engine, so it must cost
    /// microseconds even with a huge library, in unoptimized Debug builds.
    @Test func keystrokesStayCheapWithALargeLibrary() {
        let entries = (0..<5_000).map { number in
            ExpansionEntry(id: UUID(), shortcut: ";gen\(number)", trigger: number.isMultiple(of: 2) ? .space : .immediate, content: "Snippet \(number)")
        }
        var engine = ExpansionEngine(matcher: ShortcutMatcher(entries: entries, isCaseSensitive: false))
        let prose = Array("The quick brown fox jumps over the lazy dog; 1234567890 times, again and again. ")
        let keystrokes = 100_000

        let elapsed = threadCPUTime {
            for index in 0..<keystrokes {
                let character = prose[index % prose.count]
                _ = engine.handle(character == " " ? .space : .text(String(character)))
            }
        }
        let perKeystroke = elapsed / keystrokes
        print("Engine: \(perKeystroke) per keystroke with 5,000 shortcuts")
        #expect(perKeystroke < .microseconds(50))
    }

    @Test func buildingTheIndexIsQuick() {
        let entries = (0..<5_000).map { number in
            ExpansionEntry(id: UUID(), shortcut: ";gen\(number)", trigger: .space, content: "Snippet \(number)")
        }
        let elapsed = threadCPUTime {
            _ = ShortcutMatcher(entries: entries, isCaseSensitive: false)
        }
        print("Matcher index: \(elapsed) for 5,000 shortcuts")
        #expect(elapsed < .milliseconds(250))
    }
}
