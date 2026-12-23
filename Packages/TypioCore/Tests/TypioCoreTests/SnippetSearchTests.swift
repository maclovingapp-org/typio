import Foundation
import Testing
@testable import TypioCore

/// How the library's search field matches snippets (`FoldedSearchFields`).
@Suite("Library search matching")
struct LibrarySearchMatchingTests {
    let email = FoldedSearchFields(name: "Work Email", shortcut: "/email", group: "Work", content: "hello@example.com")
    let meeting = FoldedSearchFields(name: "Meeting", shortcut: "/meet", group: "", content: "Here's the meeting link: https://meet.example.com")
    let thanks = FoldedSearchFields(name: "Thank You", shortcut: "/thanks", group: "Email", content: "Thanks for reaching out. I appreciate it!")
    let cafe = FoldedSearchFields(name: "Café Address", shortcut: "/cafe", group: "", content: "12 Rue de Rivoli, Paris")

    func matches(_ fields: FoldedSearchFields, _ text: String) -> Bool {
        fields.matches(FoldedQuery(SearchQuery(text)))
    }

    @Test func matchesAcrossAllFields() {
        #expect(matches(email, "work"))       // name + group
        #expect(matches(email, "/em"))        // shortcut
        #expect(matches(email, "example"))    // content
        #expect(matches(thanks, "email"))     // group
        #expect(!matches(meeting, "paris"))
    }

    @Test func everyTermMustMatch() {
        #expect(matches(meeting, "meeting link"))
        #expect(!matches(meeting, "meeting paris"))
    }

    @Test func matchingIgnoresCaseAndDiacritics() {
        #expect(matches(cafe, "CAFE"))
        #expect(matches(cafe, "café"))
    }

    @Test func blankQueriesHaveNoTerms() {
        #expect(FoldedQuery(SearchQuery("   ")).isEmpty)
        #expect(SearchQuery(" a  b ").terms == ["a", "b"])
    }
}

@Suite("Variables and previews")
struct VariableAndPreviewTests {
    @Test func tokenizerFindsKnownAndUnknownVariables() {
        let tokens = VariableTokenizer.tokens(in: "Hi {{cursor}}, today is {{ date }} — {{mood}}")
        #expect(tokens.map(\.name) == ["cursor", "date", "mood"])
        #expect(tokens.map(\.variable) == [.cursor, .date, nil])
    }

    @Test func tokenRangesAreUTF16() {
        let text = "🎉 {{date}}"
        let token = VariableTokenizer.tokens(in: text).first
        #expect(token?.range == NSRange(location: 3, length: 8))
    }

    @Test func malformedTokensAreIgnored() {
        #expect(VariableTokenizer.tokens(in: "{{}} {date} {{ two words }} {{:iso}}").isEmpty)
    }

    @Test func tokenizerReadsOptions() {
        let token = VariableTokenizer.tokens(in: "Due {{ Date +1w -2d : d MMM }}.").first
        #expect(token?.name == "date")
        #expect(token?.offsets == [DateOffset(1, .week), DateOffset(-2, .day)])
        #expect(token?.format == "d MMM")
        #expect(token?.variable == .date)
    }

    @Test func dashedNamesStayWhole() {
        let tokens = VariableTokenizer.tokens(in: "{{first-name}} {{date-1d}}")
        #expect(tokens.map(\.name) == ["first-name", "date"])
        #expect(tokens.map(\.variable) == [nil, .date])
    }

    @Test func tokensNeverSpanLines() {
        #expect(VariableTokenizer.tokens(in: "{{date:\nd}}").isEmpty)
    }

    @Test func tokenAtLocationFindsTheCharacterUnderIt() {
        let text = "Hi {{date:iso}} there"
        #expect(VariableTokenizer.token(at: 3, in: text)?.name == "date")
        #expect(VariableTokenizer.token(at: 14, in: text)?.name == "date")
        #expect(VariableTokenizer.token(at: 15, in: text) == nil)
        #expect(VariableTokenizer.token(at: 1, in: text) == nil)
    }

    @Test func previewCollapsesWhitespace() {
        #expect(SnippetPreview.make(from: "  Hello\n\nworld\t again  ") == "Hello world again")
    }

    @Test func previewTruncatesLongContent() {
        let preview = SnippetPreview.make(from: String(repeating: "a", count: 500), maxLength: 10)
        #expect(preview == "aaaaaaaaaa…")
    }
}

@Suite("Natural sort keys")
struct NaturalSortKeyTests {
    private func sorted(_ names: [String]) -> [String] {
        names.map { ($0, NaturalSortKey.make($0)) }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    @Test func numbersSortByValue() {
        #expect(sorted(["Snippet 10", "Snippet 2", "Snippet 1"]) == ["Snippet 1", "Snippet 2", "Snippet 10"])
    }

    @Test func caseAndDiacriticsAreIgnored() {
        #expect(NaturalSortKey.make("Café") == NaturalSortKey.make("cafe"))
        #expect(sorted(["banana", "Apple", "cherry"]) == ["Apple", "banana", "cherry"])
    }

    @Test func leadingZerosDoNotChangeOrder() {
        #expect(NaturalSortKey.make("Item 007") == NaturalSortKey.make("Item 7"))
    }
}
