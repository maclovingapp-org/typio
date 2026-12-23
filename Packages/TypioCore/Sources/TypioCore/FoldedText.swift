import Darwin
import Foundation

/// Text folded once for fast, repeated searching.
///
/// Folding removes case, diacritics and width differences ("Café" → "cafe"),
/// and the result is kept as UTF-8 bytes. Two folded strings match as text
/// exactly when their bytes do, so a search is a plain byte search with the
/// C library's optimized `memmem`, with no per-character work at query time.
public struct FoldedText: Hashable, Sendable {
    public let bytes: [UInt8]

    /// Folds `text`, keeping only its first `limit` characters when given.
    public init(_ text: some StringProtocol, limit: Int? = nil) {
        let source = limit.map { String(text.prefix($0)) } ?? String(text)
        bytes = Array(Self.fold(source).utf8)
    }

    public var isEmpty: Bool { bytes.isEmpty }

    public func contains(_ other: FoldedText) -> Bool {
        firstOffset(of: other) != nil
    }

    /// The byte offset where `other` first occurs.
    public func firstOffset(of other: FoldedText) -> Int? {
        guard !other.bytes.isEmpty, other.bytes.count <= bytes.count else { return nil }
        return bytes.withUnsafeBytes { haystack in
            other.bytes.withUnsafeBytes { needle in
                memmem(haystack.baseAddress, haystack.count, needle.baseAddress, needle.count)
                    .map { haystack.baseAddress!.distance(to: $0) }
            }
        }
    }

    /// Whether the text just before a byte offset is a letter or digit, so a
    /// match at that offset is inside a word rather than at its start.
    public func isWordCharacter(before offset: Int) -> Bool {
        guard offset > 0, offset <= bytes.count else { return false }
        var start = offset - 1
        // Step back over UTF-8 continuation bytes to the scalar's first byte.
        while start > 0, bytes[start] & 0xC0 == 0x80 { start -= 1 }
        guard let scalar = String(decoding: bytes[start..<offset], as: UTF8.self).unicodeScalars.first else { return false }
        return scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }

    static func fold(_ string: String) -> String {
        string.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

/// A snippet's searchable fields, folded once and reused for every query,
/// which is what keeps filtering a large library instant while typing.
public struct FoldedSearchFields: Sendable {
    public let name: FoldedText
    public let shortcut: FoldedText
    public let group: FoldedText
    public let content: FoldedText

    public init(name: String, shortcut: String, group: String, content: String) {
        self.name = FoldedText(name)
        self.shortcut = FoldedText(shortcut)
        self.group = FoldedText(group)
        self.content = FoldedText(content)
    }

    /// Whether every term of the query appears in some field.
    public func matches(_ query: FoldedQuery) -> Bool {
        query.terms.allSatisfy { term in
            shortcut.contains(term) || name.contains(term) || group.contains(term) || content.contains(term)
        }
    }
}

/// A search query with each term folded, prepared once per search.
public struct FoldedQuery: Sendable {
    public let terms: [FoldedText]

    public init(_ query: SearchQuery) {
        terms = query.terms.map { FoldedText($0) }.filter { !$0.isEmpty }
    }

    public var isEmpty: Bool { terms.isEmpty }
}
