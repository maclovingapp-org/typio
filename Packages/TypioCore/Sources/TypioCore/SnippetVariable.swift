import Foundation

/// A placeholder that is resolved when a snippet expands, written as `{{name}}`.
///
/// Only the token grammar and the built-in names live here. Resolving values
/// (dates, clipboard, cursor placement) belongs to `SnippetRenderer`.
public enum SnippetVariable: String, CaseIterable, Sendable {
    case date
    case time
    case clipboard
    case cursor

    /// The literal text inserted into snippet content, e.g. `{{date}}`.
    public var token: String { "{{\(rawValue)}}" }

    /// Whether the value can be moved in time, as in `{{date +7d}}`.
    public var acceptsOffsets: Bool { self == .date || self == .time }
}

/// Moves a date or time before it's inserted: `+7d`, `-1w`, `+2h`.
public struct DateOffset: Hashable, Sendable {
    public enum Unit: String, CaseIterable, Sendable {
        case minute = "min"
        case hour = "h"
        case day = "d"
        case week = "w"
        case month = "mo"
        case year = "y"

        /// Accepts the short form and a few spelled-out ones. A bare `m` is
        /// rejected: it could mean minutes or months.
        init?(parsing text: String) {
            switch text.lowercased() {
            case "min", "mins", "minute", "minutes": self = .minute
            case "h", "hr", "hrs", "hour", "hours": self = .hour
            case "d", "day", "days": self = .day
            case "w", "wk", "wks", "week", "weeks": self = .week
            case "mo", "mon", "month", "months": self = .month
            case "y", "yr", "yrs", "year", "years": self = .year
            default: return nil
            }
        }

        var component: Calendar.Component {
            switch self {
            case .minute: .minute
            case .hour: .hour
            case .day: .day
            case .week: .weekOfYear
            case .month: .month
            case .year: .year
            }
        }
    }

    public var amount: Int
    public var unit: Unit

    public init(_ amount: Int, _ unit: Unit) {
        self.amount = amount
        self.unit = unit
    }

    /// As written in a token, e.g. `+7d` or `-1w`.
    public var text: String { (amount < 0 ? "-" : "+") + "\(abs(amount))\(unit.rawValue)" }
}

/// Named date formats. Anything else after the colon is used as a Unicode
/// date pattern, such as `dd/MM/yyyy`.
public enum DateFormatKeyword: String, CaseIterable, Sendable {
    case short, medium, long, full, iso
}

/// Named time formats. Anything else is used as a pattern, such as `HH:mm`.
public enum TimeFormatKeyword: String, CaseIterable, Sendable {
    case short, medium
    case twelveHour = "12h"
    case twentyFourHour = "24h"
    case iso
}

/// Ways to adjust clipboard text before it's inserted: `{{clipboard:uppercase}}`.
public enum ClipboardTransform: String, CaseIterable, Sendable {
    case uppercase, lowercase, titlecase, trimmed, singleline
}

/// A known variable together with its options, e.g. `{{date +7d:d MMM yyyy}}`.
public struct VariableExpression: Hashable, Sendable {
    public var variable: SnippetVariable
    public var offsets: [DateOffset]
    /// The text after the colon: a keyword or a pattern. `nil` means the default.
    public var format: String?

    public init(_ variable: SnippetVariable, offsets: [DateOffset] = [], format: String? = nil) {
        self.variable = variable
        self.offsets = offsets
        let trimmed = format.map(VariableTokenizer.sanitizedFormat)
        self.format = trimmed?.isEmpty == false ? trimmed : nil
    }

    /// Whether Typio can resolve these options for this variable.
    public var isValid: Bool {
        switch variable {
        case .date, .time:
            true
        case .clipboard:
            offsets.isEmpty && (format.map { ClipboardTransform(rawValue: $0.lowercased()) != nil } ?? true)
        case .cursor:
            offsets.isEmpty && format == nil
        }
    }

    /// The text to put in snippet content. Options are omitted when unused,
    /// so the default reads exactly as before: `{{date}}`.
    public var token: String {
        var body = variable.rawValue
        for offset in offsets where offset.amount != 0 {
            body += " " + offset.text
        }
        if let format { body += ":" + format }
        return "{{\(body)}}"
    }
}

/// A `{{…}}` placeholder found in snippet content.
public struct VariableToken: Hashable, Sendable {
    /// The UTF-16 range of the whole token including braces, for use with AppKit text.
    public let range: NSRange
    /// The name before any options, lowercased.
    public let name: String
    public let offsets: [DateOffset]
    /// The text after the colon, trimmed, or `nil` when there is none.
    public let format: String?
    /// Set when an option couldn't be read, such as an unknown unit in `+3q`.
    let hasMalformedOptions: Bool

    /// The resolved variable and options, or `nil` if Typio doesn't know the
    /// name or can't use the options. Such tokens are left as written.
    public var expression: VariableExpression? {
        guard !hasMalformedOptions, let variable = SnippetVariable(rawValue: name) else { return nil }
        let expression = VariableExpression(variable, offsets: offsets, format: format)
        return expression.isValid ? expression : nil
    }

    /// The built-in variable this token refers to, or `nil` if it can't be resolved.
    public var variable: SnippetVariable? { expression?.variable }
}

/// Finds `{{name}}` placeholders in snippet content.
///
/// The grammar is `{{name [±N unit]… [:format]}}`: a name, optional time
/// offsets, and an optional format after the first colon. Tokens never span
/// lines, so editors can restyle line by line.
public enum VariableTokenizer {
    private static let expression: NSRegularExpression = {
        // A candidate is anything between double braces on one line; the body
        // is then parsed by hand. The pattern is a literal, so if it were
        // invalid the tests would fail immediately.
        try! NSRegularExpression(pattern: #"\{\{([^{}\n\r]*)\}\}"#)
    }()

    public static func tokens(in text: String) -> [VariableToken] {
        let fullRange = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: fullRange).compactMap { match in
            guard let bodyRange = Range(match.range(at: 1), in: text) else { return nil }
            return parse(text[bodyRange], range: match.range)
        }
    }

    /// The token containing the character at a UTF-16 location.
    public static func token(at location: Int, in text: String) -> VariableToken? {
        tokens(in: text).first { NSLocationInRange(location, $0.range) }
    }

    /// Removes characters a format can't contain without breaking the token.
    public static func sanitizedFormat(_ format: String) -> String {
        String(format.filter { $0 != "{" && $0 != "}" && !$0.isNewline })
            .trimmingCharacters(in: .whitespaces)
    }

    private static func parse(_ body: Substring, range: NSRange) -> VariableToken? {
        var rest = body.drop { $0 == " " || $0 == "\t" }

        // The name. A dash followed by a digit starts an offset, so `date-1d` works.
        var name = ""
        while let character = rest.first, isNameCharacter(character) {
            if character == "-", rest.dropFirst().first?.isASCIIDigit == true { break }
            name.append(character)
            rest = rest.dropFirst()
        }
        guard !name.isEmpty else { return nil }

        var offsets: [DateOffset] = []
        var format: String?
        var isMalformed = false

        while true {
            rest = rest.drop { $0 == " " || $0 == "\t" }
            guard let character = rest.first else { break }

            if character == ":" {
                let value = rest.dropFirst().trimmingCharacters(in: .whitespaces)
                format = value.isEmpty ? nil : value
                break
            }
            guard character == "+" || character == "-" else {
                // Anything else, like `{{ two words }}`, isn't a variable at all.
                return nil
            }

            let sign = character == "-" ? -1 : 1
            rest = rest.dropFirst().drop { $0 == " " || $0 == "\t" }
            let digits = rest.prefix { $0.isASCIIDigit }
            rest = rest.dropFirst(digits.count).drop { $0 == " " || $0 == "\t" }
            let unitText = rest.prefix { $0.isLetter }
            rest = rest.dropFirst(unitText.count)

            if digits.count <= 6, let amount = Int(digits), let unit = DateOffset.Unit(parsing: String(unitText)) {
                offsets.append(DateOffset(sign * amount, unit))
            } else {
                isMalformed = true
            }
        }

        return VariableToken(
            range: range,
            name: name.lowercased(),
            offsets: offsets,
            format: format,
            hasMalformedOptions: isMalformed
        )
    }

    private static func isNameCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "_" || character == "." || character == "-")
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
