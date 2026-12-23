import Foundation

/// A snippet as the expansion engine sees it: just enough to recognize and expand it.
public struct ExpansionEntry: Hashable, Sendable {
    public var id: UUID
    public var shortcut: String
    public var trigger: ExpansionTrigger
    public var content: String

    public init(id: UUID, shortcut: String, trigger: ExpansionTrigger, content: String) {
        self.id = id
        self.shortcut = shortcut
        self.trigger = trigger
        self.content = content
    }
}

/// A recognized shortcut.
public struct ExpansionMatch: Hashable, Sendable {
    public let entry: ExpansionEntry
    /// The shortcut exactly as it was typed, which may differ in case from the stored one.
    public let typedText: String
    /// Characters (grapheme clusters) to remove before inserting the expansion.
    public var typedLength: Int { typedText.count }
}

/// Recognizes shortcuts at the end of the typing buffer.
///
/// Built once whenever the library changes, then queried on every keystroke,
/// so lookups only consider shortcuts ending in the character just typed.
///
/// A shortcut only matches at a word boundary: when nothing precedes it or the
/// preceding character isn't a letter or digit. That keeps `/email` from
/// firing inside `example.com/email`, and `addr` inside `headdress`.
///
/// Ambiguous shortcuts (the same shortcut on two snippets) are left out
/// entirely, so Typio never has to guess which one you meant.
public struct ShortcutMatcher: Sendable {
    private struct Candidate: Sendable {
        let entry: ExpansionEntry
        let key: [Character]
    }

    public let isCaseSensitive: Bool
    /// Length of the longest shortcut, which bounds how much typing is remembered.
    public let maxShortcutLength: Int
    private let candidatesByLastCharacter: [Character: [Candidate]]

    public static let empty = ShortcutMatcher(entries: [], isCaseSensitive: true)

    public init(entries: [ExpansionEntry], isCaseSensitive: Bool) {
        self.isCaseSensitive = isCaseSensitive

        var byKey: [[Character]: [ExpansionEntry]] = [:]
        for entry in entries {
            let shortcut = entry.shortcut
            guard !shortcut.isEmpty, !shortcut.contains(where: \.isWhitespace) else { continue }
            byKey[Self.normalize(shortcut, caseSensitive: isCaseSensitive), default: []].append(entry)
        }

        var index: [Character: [Candidate]] = [:]
        var longest = 0
        for (key, group) in byKey where group.count == 1 {
            guard let last = key.last else { continue }
            index[last, default: []].append(Candidate(entry: group[0], key: key))
            longest = max(longest, key.count)
        }
        // Prefer the longest shortcut when several end the buffer (e.g. `/email1` over `1`).
        candidatesByLastCharacter = index.mapValues { $0.sorted { $0.key.count > $1.key.count } }
        maxShortcutLength = longest
    }

    public var isEmpty: Bool { candidatesByLastCharacter.isEmpty }

    /// A shortcut with the given trigger that ends the buffer, if any.
    public func match(in buffer: [Character], trigger: ExpansionTrigger) -> ExpansionMatch? {
        guard let last = buffer.last,
              let candidates = candidatesByLastCharacter[normalize(last)] else { return nil }

        for candidate in candidates where candidate.entry.trigger == trigger {
            let length = candidate.key.count
            guard buffer.count >= length else { continue }
            let start = buffer.count - length
            guard isBoundary(before: start, in: buffer) else { continue }
            let typed = buffer[start...]
            if zip(typed, candidate.key).allSatisfy({ normalize($0) == $1 }) {
                return ExpansionMatch(entry: candidate.entry, typedText: String(typed))
            }
        }
        return nil
    }

    private func isBoundary(before index: Int, in buffer: [Character]) -> Bool {
        guard index > 0 else { return true }
        let previous = buffer[index - 1]
        return !(previous.isLetter || previous.isNumber)
    }

    private func normalize(_ character: Character) -> Character {
        guard !isCaseSensitive else { return character }
        return Self.fold(character)
    }

    private static func normalize(_ string: String, caseSensitive: Bool) -> [Character] {
        caseSensitive ? Array(string) : string.map(fold)
    }

    private static func fold(_ character: Character) -> Character {
        let lowered = character.lowercased()
        // Lowercasing can occasionally change the grapheme count; keep the original then.
        return lowered.count == 1 ? Character(lowered) : character
    }
}
