import Foundation

/// Values that variables resolve to, captured at the moment of expansion.
public struct SnippetRenderContext: Sendable {
    public var date: Date
    public var locale: Locale
    public var timeZone: TimeZone
    /// Used for offsets like `+1mo`, so months and daylight saving are handled properly.
    public var calendar: Calendar
    /// The clipboard's text, or `nil` if it holds none.
    public var clipboard: String?

    public init(
        date: Date = .now,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent,
        calendar: Calendar = .autoupdatingCurrent,
        clipboard: String? = nil
    ) {
        self.date = date
        self.locale = locale
        self.timeZone = timeZone
        self.calendar = calendar
        self.clipboard = clipboard
    }
}

/// A snippet ready to insert.
public struct RenderedSnippet: Hashable, Sendable {
    /// The final text, with every known variable replaced.
    public let text: String
    /// Where `{{cursor}}` was, as a UTF-16 offset from the start (for Accessibility).
    public let caretUTF16Offset: Int?
    /// Characters between `{{cursor}}` and the end (for moving the caret with ←).
    public let charactersAfterCaret: Int?

    public var hasCaret: Bool { caretUTF16Offset != nil }
}

/// Resolves `{{variables}}` in snippet content.
///
/// Built on `VariableTokenizer`, so adding a variable means adding a case to
/// `SnippetVariable` and a line here. Unknown tokens, and tokens with options
/// Typio can't use, are left exactly as written, so a typo is visible rather
/// than silently dropped.
public enum SnippetRenderer {
    public static func render(_ content: String, context: SnippetRenderContext) -> RenderedSnippet {
        let tokens = VariableTokenizer.tokens(in: content)
        guard !tokens.isEmpty else {
            return RenderedSnippet(text: content, caretUTF16Offset: nil, charactersAfterCaret: nil)
        }

        let source = content as NSString
        var output = ""
        var caretIndex: String.Index?
        var location = 0

        for token in tokens {
            output += source.substring(with: NSRange(location: location, length: token.range.location - location))
            location = token.range.location + token.range.length

            guard let expression = token.expression else {
                output += source.substring(with: token.range)
                continue
            }
            if expression.variable == .cursor {
                // Only the first cursor counts; extra ones are simply removed.
                if caretIndex == nil { caretIndex = output.endIndex }
            } else {
                output += value(of: expression, context: context) ?? ""
            }
        }
        output += source.substring(from: location)

        guard let caretIndex else {
            return RenderedSnippet(text: output, caretUTF16Offset: nil, charactersAfterCaret: nil)
        }
        return RenderedSnippet(
            text: output,
            caretUTF16Offset: output[..<caretIndex].utf16.count,
            charactersAfterCaret: output[caretIndex...].count
        )
    }

    /// The text a variable stands for, or `nil` for `{{cursor}}`, which has none.
    public static func value(of expression: VariableExpression, context: SnippetRenderContext) -> String? {
        switch expression.variable {
        case .date:
            let date = shifted(context.date, by: expression.offsets, context: context)
            return formatDate(date, format: expression.format, context: context)
        case .time:
            let date = shifted(context.date, by: expression.offsets, context: context)
            return formatTime(date, format: expression.format, context: context)
        case .clipboard:
            let text = context.clipboard ?? ""
            return expression.format.flatMap { ClipboardTransform(rawValue: $0.lowercased()) }
                .map { transform($0, text, locale: context.locale) } ?? text
        case .cursor:
            return nil
        }
    }

    private static func shifted(_ date: Date, by offsets: [DateOffset], context: SnippetRenderContext) -> Date {
        var calendar = context.calendar
        calendar.timeZone = context.timeZone
        return offsets.reduce(date) { date, offset in
            calendar.date(byAdding: offset.unit.component, value: offset.amount, to: date) ?? date
        }
    }

    /// Long style by default: "September 23, 2026" in the user's locale.
    private static func formatDate(_ date: Date, format: String?, context: SnippetRenderContext) -> String {
        guard let format else { return date.formatted(style(date: .long, context: context)) }
        return switch DateFormatKeyword(rawValue: format.lowercased()) {
        case .short: date.formatted(style(date: .numeric, context: context))
        case .medium: date.formatted(style(date: .abbreviated, context: context))
        case .long: date.formatted(style(date: .long, context: context))
        case .full: date.formatted(style(date: .complete, context: context))
        case .iso: formatPattern(date, "yyyy-MM-dd", context: context, posix: true)
        case nil: formatPattern(date, format, context: context)
        }
    }

    /// Shortened by default: "11:06 AM" in the user's locale.
    private static func formatTime(_ date: Date, format: String?, context: SnippetRenderContext) -> String {
        guard let format else { return date.formatted(style(time: .shortened, context: context)) }
        return switch TimeFormatKeyword(rawValue: format.lowercased()) {
        case .short: date.formatted(style(time: .shortened, context: context))
        case .medium: date.formatted(style(time: .standard, context: context))
        case .twelveHour: formatPattern(date, "h:mm a", context: context)
        case .twentyFourHour: formatPattern(date, "HH:mm", context: context)
        case .iso: formatPattern(date, "HH:mm:ss", context: context, posix: true)
        case nil: formatPattern(date, format, context: context)
        }
    }

    private static func style(
        date: Date.FormatStyle.DateStyle = .omitted,
        time: Date.FormatStyle.TimeStyle = .omitted,
        context: SnippetRenderContext
    ) -> Date.FormatStyle {
        var style = Date.FormatStyle(date: date, time: time, locale: context.locale, calendar: context.calendar)
        style.timeZone = context.timeZone
        return style
    }

    /// A Unicode date pattern such as `dd/MM/yyyy`. Month and day names come
    /// from the user's locale; ISO formats use fixed ASCII digits.
    private static func formatPattern(_ date: Date, _ pattern: String, context: SnippetRenderContext, posix: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = posix ? Locale(identifier: "en_US_POSIX") : context.locale
        var calendar = posix ? Calendar(identifier: .gregorian) : context.calendar
        calendar.timeZone = context.timeZone
        formatter.calendar = calendar
        formatter.timeZone = context.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    private static func transform(_ transform: ClipboardTransform, _ text: String, locale: Locale) -> String {
        switch transform {
        case .uppercase: text.uppercased(with: locale)
        case .lowercase: text.lowercased(with: locale)
        case .titlecase: text.capitalized(with: locale)
        case .trimmed: text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .singleline: text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }

    /// Whether rendering needs the clipboard, so it's only read when used.
    public static func usesClipboard(_ content: String) -> Bool {
        VariableTokenizer.tokens(in: content).contains { $0.variable == .clipboard }
    }
}
