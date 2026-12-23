import Foundation

/// A parsed search string. Each whitespace-separated term must match somewhere.
public struct SearchQuery: Hashable, Sendable {
    public let terms: [String]

    public init(_ text: String) {
        terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    public var isEmpty: Bool { terms.isEmpty }
}
