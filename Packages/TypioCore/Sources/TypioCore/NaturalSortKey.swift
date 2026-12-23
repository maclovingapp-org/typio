import Foundation

/// A precomputed key for fast "natural" ordering of names.
///
/// Case and diacritics are folded and runs of digits are zero-padded, so plain
/// string comparison orders "Snippet 2" before "Snippet 10" and "café" beside
/// "Cafe". Computing the key once per item keeps sorting thousands of snippets
/// cheap; comparing with Foundation's options on every comparison is not.
public enum NaturalSortKey {
    private static let digitWidth = 12

    public static func make(_ string: String) -> String {
        let folded = string.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var key = ""
        key.reserveCapacity(folded.utf8.count + 8)
        var digits = ""
        func flushDigits() {
            guard !digits.isEmpty else { return }
            let trimmed = digits.drop { $0 == "0" }
            let significant = trimmed.isEmpty ? "0" : String(trimmed)
            if significant.count < digitWidth {
                key.append(String(repeating: "0", count: digitWidth - significant.count))
            }
            key.append(significant)
            digits = ""
        }
        for character in folded {
            if character.isASCII, character.isNumber {
                digits.append(character)
            } else {
                flushDigits()
                key.append(character)
            }
        }
        flushDigits()
        return key
    }
}
