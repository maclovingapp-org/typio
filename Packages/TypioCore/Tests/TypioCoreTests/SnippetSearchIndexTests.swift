import Foundation
import Testing
@testable import TypioCore

@Suite("Quick Search index")
struct SnippetSearchIndexTests {
    typealias Index = SnippetSearchIndex<String>

    let index = Index([
        .init(id: "email", name: "Work Email", shortcut: "/email", content: "hello@example.com", group: "Work"),
        .init(id: "thanks", name: "Thank You", shortcut: "/thanks", content: "Thanks for reaching out.", group: "Email"),
        .init(id: "meet", name: "Meeting", shortcut: "/meet", content: "Here's the meeting link", group: "Work"),
        .init(id: "cafe", name: "Café Address", shortcut: "/cafe", content: "12 Rue de Rivoli", group: "Personal"),
    ])

    @Test func emptyQueryReturnsEverythingInOrder() {
        #expect(index.search("") == ["email", "thanks", "meet", "cafe"])
        #expect(index.search("  ", limit: 2) == ["email", "thanks"])
    }

    @Test func exactShortcutWins() {
        #expect(index.search("/email").first == "email")
    }

    @Test func shortcutAndNameOutrankGroupAndContent() {
        #expect(index.search("email") == ["email", "thanks"])
    }

    @Test func contentMatches() {
        #expect(index.search("rivoli") == ["cafe"])
    }

    @Test func everyTermMustMatch() {
        #expect(index.search("work link") == ["meet"])
    }

    @Test func foldingIgnoresCaseAndAccents() {
        #expect(index.search("CAFÉ") == ["cafe"])
        #expect(index.search("cafe") == ["cafe"])
    }

    @Test func fuzzyMatchesAbbreviations() {
        #expect(index.search("wkeml") == ["email"])
        #expect(index.search("zzz").isEmpty)
    }

    @Test func fuzzyMatchesMustStartAWord() {
        let homes = Index([.init(id: "home", name: "Home Address", shortcut: "/addr", content: "", group: "")])
        #expect(homes.search("mee").isEmpty)
        #expect(homes.search("had") == ["home"])
    }

    @Test func resultsAreLimited() {
        let many = Index((0..<500).map { .init(id: "\($0)", name: "Snippet \($0)", shortcut: "/s\($0)", content: "", group: "") })
        #expect(many.search("snippet", limit: 20).count == 20)
    }

    @Test func fastEnoughForEveryKeystroke() {
        let documents = (0..<5000).map { number in
            Index.Document(
                id: "\(number)",
                name: "Generated Snippet \(number)",
                shortcut: "/gen\(number)",
                content: String(repeating: "Lorem ipsum dolor sit amet. ", count: 20),
                group: "Group \(number % 10)"
            )
        }
        let large = Index(documents)
        let elapsed = threadCPUTime {
            for query in ["g", "ge", "gen", "gen4", "gen49", "gen499", "zzz"] {
                _ = large.search(query)
            }
        }
        print("Search index: \(elapsed) CPU for 7 queries")
        // Seven keystrokes; each must stay far below a frame even in Debug builds.
        #expect(elapsed < .milliseconds(7 * 60))
    }
}
