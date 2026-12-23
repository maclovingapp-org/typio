import Testing
@testable import TypioCore

@Suite("Folded text")
struct FoldedTextTests {
    @Test func matchingIgnoresCaseAccentsAndWidth() {
        let text = FoldedText("Café CRÈME ｆｕｌｌ")
        #expect(text.contains(FoldedText("cafe")))
        #expect(text.contains(FoldedText("creme")))
        #expect(text.contains(FoldedText("FULL")))
        #expect(!text.contains(FoldedText("tea")))
    }

    @Test func offsetsAndWordBoundaries() {
        let text = FoldedText("Work Email")
        #expect(text.firstOffset(of: FoldedText("email")) == 5)
        #expect(!text.isWordCharacter(before: 5))
        #expect(text.isWordCharacter(before: 3))
        #expect(!text.isWordCharacter(before: 0))
    }

    @Test func wordBoundariesUnderstandMultibyteCharacters() {
        let text = FoldedText("日本語メール 🎉mail")
        let mail = text.firstOffset(of: FoldedText("mail"))!
        #expect(!text.isWordCharacter(before: mail))
        let japanese = FoldedText("日本語メール").firstOffset(of: FoldedText("メール"))!
        #expect(FoldedText("日本語メール").isWordCharacter(before: japanese))
    }

    @Test func emptyTermsMatchNothing() {
        #expect(!FoldedText("anything").contains(FoldedText("")))
        #expect(FoldedQuery(SearchQuery("   ")).isEmpty)
    }

    @Test func limitKeepsOnlyThePrefix() {
        #expect(FoldedText("abcdef", limit: 3) == FoldedText("abc"))
    }

    @Test func fieldsMatchEveryTermAnywhere() {
        let fields = FoldedSearchFields(name: "Work Email", shortcut: ";email", group: "Office", content: "hello@example.com")
        #expect(fields.matches(FoldedQuery(SearchQuery("work example"))))
        #expect(fields.matches(FoldedQuery(SearchQuery("OFFICE ;em"))))
        #expect(!fields.matches(FoldedQuery(SearchQuery("work home"))))
    }

    @Test func foldedFieldsFilterALargeLibraryQuickly() {
        let fields = (0..<5_000).map { number in
            FoldedSearchFields(
                name: "Generated Snippet \(number)",
                shortcut: ";gen\(number)",
                group: "Group \(number % 10)",
                content: String(repeating: "Lorem ipsum dolor sit amet. ", count: 20)
            )
        }
        let elapsed = threadCPUTime {
            for text in ["g", "ge", "gen", "gen4", "gen49", "gen499", "zzz"] {
                let query = FoldedQuery(SearchQuery(text))
                _ = fields.filter { $0.matches(query) }
            }
        }
        print("Library filter: \(elapsed) CPU for 7 queries")
        #expect(elapsed < .milliseconds(7 * 30))
    }
}
