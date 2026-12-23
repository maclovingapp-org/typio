/// Defines when a typed shortcut gets replaced by its snippet.
///
/// Raw values are persisted, so existing cases must never be renamed.
public enum ExpansionTrigger: String, CaseIterable, Codable, Sendable {
    /// Expand the moment the last character of the shortcut is typed.
    case immediate
    /// Expand when Space is pressed after the shortcut.
    case space
    /// Expand when Return is pressed after the shortcut.
    case `return`
    /// Expand when Tab is pressed after the shortcut.
    case tab
    /// Expand when punctuation such as `.`, `,` or `!` follows the shortcut.
    case punctuation

    /// Typio's global default.
    public static let `default`: ExpansionTrigger = .space
}
