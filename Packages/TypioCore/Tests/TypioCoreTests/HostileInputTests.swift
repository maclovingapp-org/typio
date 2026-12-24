import CryptoKit
import Foundation
import Testing
@testable import TypioCore

/// Files in a sync folder come from outside this Mac: a damaged or planted
/// one must not crash Typio, which would then crash at every launch.
@Suite("Damaged and hostile sync files")
struct HostileInputTests {
    @Test(arguments: [0, -1, Int(UInt32.max) + 1, 4_000_000_000])
    func absurdKeySettingsAreRefused(iterations: Int) {
        let encryption = SyncFolderManifest.Encryption(iterations: iterations, salt: Data(count: 16), check: Data())
        #expect(throws: SyncError.damaged) { try SyncCrypto.unlock(encryption, passphrase: "x") }
    }

    @Test func anEmptySaltIsRefused() {
        let encryption = SyncFolderManifest.Encryption(iterations: 1_000, salt: Data(), check: Data())
        #expect(throws: SyncError.damaged) { try SyncCrypto.unlock(encryption, passphrase: "x") }
    }

    @Test func hugeUseCountsDoNotOverflow() throws {
        let id = UUID()
        let huge = [id: SyncUsage(count: .max, lastUsedAt: nil)]
        let total = try #require(SyncMerge.totalUsage([huge, huge])[id]?.count)
        #expect(total + 1 > total)
        let count = TypingStatCount(characters: .max, expansions: .max)
        #expect((count + count).characters > 0)
        #expect(SyncMerge.totalUsage([[id: SyncUsage(count: 2, lastUsedAt: nil)], [id: SyncUsage(count: 3, lastUsedAt: nil)]])[id]?.count == 5)
    }

    @Test func impossibleDaysAreIgnored() throws {
        let mac = UUID(), snippet = UUID()
        func json(_ day: String) -> Data {
            Data(#"{"macs":[{"id":"\#(mac)","days":[{"day":\#(day),"rows":[{"s":"\#(snippet)","c":5,"n":1}]}]}]}"#.utf8)
        }
        #expect(try JSONDecoder().decode(TypingStatsHistory.self, from: json("-9000000000000000000")).rows.isEmpty)
        #expect(try JSONDecoder().decode(TypingStatsHistory.self, from: json("20261224")).rows.count == 1)
        #expect(try JSONDecoder().decode(TypingStatsHistory.self, from: json("0")).rows.count == 1)
    }

    @Test func randomBytesNeverCrashTheReaders() {
        var generator = SystemRandomNumberGenerator()
        let key = SymmetricKey(size: .bits256)
        for length in 0..<400 {
            let bytes = Data((0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) })
            _ = try? SyncDocument.decode(bytes)
            _ = try? SyncFolderManifest.decode(bytes)
            _ = try? LibraryImport.read(bytes)
            _ = try? SyncCrypto.open(Data("TYPIO-SEALED-1\n".utf8) + bytes, with: key)
        }
    }
}

/// The engine runs inside the keyboard tap, on every key press in every app.
@Suite("Large libraries", .serialized)
struct LargeLibraryTests {
    private func entries(_ count: Int, sameEnding: Bool) -> [ExpansionEntry] {
        (0..<count).map { ExpansionEntry(id: UUID(), shortcut: sameEnding ? ";s\($0)x" : ";s\($0)", trigger: $0 % 2 == 0 ? .space : .immediate, content: "text \($0)") }
    }

    @Test(arguments: [false, true])
    func aKeystrokeIsCheckedInMicroseconds(sameEnding: Bool) {
        var engine = ExpansionEngine(matcher: ShortcutMatcher(entries: entries(5_000, sameEnding: sameEnding), isCaseSensitive: false))
        let text = Array(String(repeating: "Extra fix for the ;s12 box, next. ", count: 300)).map(String.init)
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for character in text { _ = engine.handle(character == " " ? .space : .text(character)) }
        }
        let each = elapsed / text.count
        print("STRESS keystroke, 5,000 snippets, same ending \(sameEnding): \(each)")
        #expect(each < .milliseconds(5))
    }

    @Test func aFirstConnectionOfTwoLargeLibraries() {
        func library(_ offset: Int) -> SyncContent {
            var content = SyncContent()
            for index in 0..<5_000 {
                let id = UUID()
                content.snippets[id] = SyncSnippet(
                    id: id, name: "Reply number \(index + offset)", shortcut: ";r\(index + offset)", content: "Text \(index)", notes: "", trigger: nil,
                    isEnabled: true, isFavorite: false, trashedAt: nil, groupID: nil, kind: "plainText",
                    createdAt: .distantPast, updatedAt: .distantPast, modifiedAt: .distantPast
                )
            }
            return content
        }
        let local = library(0), folder = library(0), other = library(10_000)
        let clock = ContinuousClock()
        var found = 0
        let same = clock.measure { found = SyncMerge.duplicatesOnFirstConnection(local: local, folder: folder).count }
        let different = clock.measure { _ = SyncMerge.duplicatesOnFirstConnection(local: local, folder: other) }
        print("STRESS first connection, 5,000 + 5,000 snippets: same \(same), different \(different)")
        #expect(found == 5_000)
    }

    @Test func rendersAwkwardContent() {
        let context = SnippetRenderContext(clipboard: String(repeating: "é👩‍👩‍👧", count: 10_000))
        for content in [String(repeating: "{{", count: 20_000), String(repeating: "{{clipboard:uppercase}}", count: 20), "{{date +999999999999999999999d}}",
                        "{{date +2147483647y}}", "{{cursor}}{{cursor}}👩‍👩‍👧", "{{date:\u{0}}}", String(repeating: "a", count: 1_000_000)] {
            _ = SnippetRenderer.render(content, context: context)
        }
    }
}
