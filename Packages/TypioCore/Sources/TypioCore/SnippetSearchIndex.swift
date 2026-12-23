import Foundation

/// A search index for launchers, built once and queried on every keystroke.
///
/// Each field is folded once when the index is built (`FoldedText`), so a
/// query does only byte substring searches and a cheap fuzzy pass over names
/// and shortcuts. That keeps ranking thousands of long snippets far under a
/// frame, even on slow Macs.
public struct SnippetSearchIndex<ID: Hashable & Sendable>: Sendable {
    public struct Document: Sendable {
        public let id: ID
        public let name: String
        public let shortcut: String
        public let content: String
        public let group: String

        public init(id: ID, name: String, shortcut: String, content: String, group: String) {
            self.id = id
            self.name = name
            self.shortcut = shortcut
            self.content = content
            self.group = group
        }
    }

    private struct Entry: Sendable {
        let id: ID
        let name: FoldedText
        let shortcut: FoldedText
        let content: FoldedText
        let group: FoldedText
        let nameScalars: [Unicode.Scalar]
        let shortcutScalars: [Unicode.Scalar]
    }

    /// One word of the query, folded and prepared once per search.
    private struct Term {
        let text: FoldedText
        let scalars: [Unicode.Scalar]

        init(_ word: String) {
            text = FoldedText(word)
            scalars = Array(String(decoding: text.bytes, as: UTF8.self).unicodeScalars)
        }
    }

    private let entries: [Entry]

    /// Content longer than this is only searched in its first part; nobody
    /// finds a snippet by a phrase buried thousands of characters in.
    public static var contentPrefixLength: Int { 2_000 }

    public init(_ documents: [Document]) {
        entries = documents.map { document in
            let name = FoldedText(document.name)
            let shortcut = FoldedText(document.shortcut)
            return Entry(
                id: document.id,
                name: name,
                shortcut: shortcut,
                content: FoldedText(document.content, limit: Self.contentPrefixLength),
                group: FoldedText(document.group),
                nameScalars: Array(String(decoding: name.bytes, as: UTF8.self).unicodeScalars),
                shortcutScalars: Array(String(decoding: shortcut.bytes, as: UTF8.self).unicodeScalars)
            )
        }
    }

    /// Builds the index from text that's already folded, such as the library
    /// window's search cache, so nothing is folded again. Content is searched
    /// in full; byte search makes that cheap.
    public init(prepared items: [(id: ID, fields: FoldedSearchFields)]) {
        entries = items.map { item in
            Entry(
                id: item.id,
                name: item.fields.name,
                shortcut: item.fields.shortcut,
                content: item.fields.content,
                group: item.fields.group,
                nameScalars: Array(String(decoding: item.fields.name.bytes, as: UTF8.self).unicodeScalars),
                shortcutScalars: Array(String(decoding: item.fields.shortcut.bytes, as: UTF8.self).unicodeScalars)
            )
        }
    }

    public var count: Int { entries.count }

    /// Ids of matching documents, best first, at most `limit`. Ties keep index order.
    public func search(_ query: String, limit: Int = 50) -> [ID] {
        let terms = query.split(whereSeparator: \.isWhitespace).map { Term(String($0)) }.filter { !$0.text.isEmpty }
        guard !terms.isEmpty else { return Array(entries.prefix(limit).map(\.id)) }

        var scored: [(offset: Int, score: Int)] = []
        scored.reserveCapacity(min(entries.count, 256))
        for (offset, entry) in entries.enumerated() {
            var total = 0
            var matchesAll = true
            for term in terms {
                guard let score = Self.score(term, in: entry) else {
                    matchesAll = false
                    break
                }
                total += score
            }
            if matchesAll { scored.append((offset, total)) }
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.offset < $1.offset }
        return scored.prefix(limit).map { entries[$0.offset].id }
    }

    // MARK: - Scoring

    private static func score(_ term: Term, in entry: Entry) -> Int? {
        if let score = fieldScore(term.text, entry.shortcut, exact: 1000, prefix: 800, contains: 500) { return score }
        if let score = fieldScore(term.text, entry.name, exact: 900, prefix: 700, contains: 400) { return score }
        if let score = fieldScore(term.text, entry.group, exact: 300, prefix: 250, contains: 200) { return score }
        if entry.content.contains(term.text) { return 100 }
        let fuzzy = max(fuzzyScore(term.scalars, entry.nameScalars) ?? -1, fuzzyScore(term.scalars, entry.shortcutScalars) ?? -1)
        return fuzzy >= 0 ? 50 + fuzzy : nil
    }

    private static func fieldScore(_ term: FoldedText, _ field: FoldedText, exact: Int, prefix: Int, contains: Int) -> Int? {
        guard let offset = field.firstOffset(of: term) else { return nil }
        if offset == 0 {
            return term.bytes.count == field.bytes.count ? exact : prefix
        }
        return field.isWordCharacter(before: offset) ? contains : contains + 50
    }

    /// Subsequence match favouring word starts and runs, 0...40.
    ///
    /// The first character must begin a word, so "wkeml" finds "Work Email"
    /// but "mee" doesn't wander into "hoMe addrEss".
    private static func fuzzyScore(_ pattern: [Unicode.Scalar], _ text: [Unicode.Scalar]) -> Int? {
        guard !pattern.isEmpty, pattern.count <= text.count else { return nil }
        guard let start = text.indices.first(where: { index in
            text[index] == pattern[0] && (index == 0 || !isWordScalar(text[index - 1]))
        }) else { return nil }
        var patternIndex = 0
        var score = 0
        var previousMatch = -2
        for (index, scalar) in text.enumerated().dropFirst(start) where patternIndex < pattern.count {
            guard scalar == pattern[patternIndex] else { continue }
            if index == 0 || !isWordScalar(text[index - 1]) { score += 3 }
            if previousMatch == index - 1 { score += 2 }
            previousMatch = index
            patternIndex += 1
        }
        return patternIndex == pattern.count ? min(40, score) : nil
    }

    private static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }
}
