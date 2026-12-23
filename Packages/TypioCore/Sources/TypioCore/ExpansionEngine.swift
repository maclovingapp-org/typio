/// One keystroke, reduced to what matters for recognizing shortcuts.
public enum KeyInput: Hashable, Sendable {
    /// Text the keystroke produced, such as "a", "É" or "🎉".
    case text(String)
    case space
    case `return`
    case tab
    case backspace
    /// Something that makes the recent typing meaningless: a click, arrow key,
    /// ⌘ or ⌃ shortcut, switching apps and so on.
    case reset
}

/// What the key event layer should do after the engine sees a keystroke.
public enum EngineDecision: Hashable, Sendable {
    /// Let the keystroke through; nothing to expand.
    case passThrough
    /// Let the keystroke through, then expand. Used by immediate shortcuts,
    /// whose last character must reach the app before it's replaced.
    case expandAfterKeystroke(ExpansionMatch)
    /// Hold the keystroke back, expand, then re-send the delimiter after the
    /// expansion so it lands in the right place.
    case expandReplacingDelimiter(ExpansionMatch, delimiter: Delimiter)
}

/// The key that finished a delimiter-triggered shortcut.
public enum Delimiter: Hashable, Sendable {
    case space
    case `return`
    case tab
    case punctuation(Character)

    public var trigger: ExpansionTrigger {
        switch self {
        case .space: .space
        case .return: .return
        case .tab: .tab
        case .punctuation: .punctuation
        }
    }

    /// The text the delimiter would have typed. Return and Tab are re-sent
    /// as keys instead, because apps give them meaning beyond their text.
    public var text: String? {
        switch self {
        case .space: " "
        case .punctuation(let character): String(character)
        case .return, .tab: nil
        }
    }

    /// What precedes the caret once the delimiter has been re-sent.
    var boundary: Character {
        switch self {
        case .space: " "
        case .return: "\n"
        case .tab: "\t"
        case .punctuation(let character): character
        }
    }

    /// Punctuation that ends a shortcut when it uses the punctuation trigger.
    public static let punctuationCharacters: Set<Character> = [
        ".", ",", "!", "?", ";", ":", ")", "]", "}", "\"", "'", "…", "»", "”", "’",
    ]
}

/// Recognizes shortcuts from a stream of keystrokes.
///
/// Remembers only the last few characters, never more than the longest
/// shortcut plus one character of context, and only in memory. Nothing typed
/// is ever stored or logged; the buffer exists purely to spot shortcuts.
public struct ExpansionEngine: Sendable {
    public private(set) var matcher: ShortcutMatcher
    public private(set) var buffer: [Character] = []

    public init(matcher: ShortcutMatcher = .empty) {
        self.matcher = matcher
    }

    /// Replaces the shortcut set. The buffer is cleared: old context can't
    /// complete a shortcut that didn't exist when it was typed.
    public mutating func update(matcher: ShortcutMatcher) {
        self.matcher = matcher
        buffer.removeAll()
    }

    public mutating func reset() {
        buffer.removeAll()
    }

    public mutating func handle(_ input: KeyInput) -> EngineDecision {
        switch input {
        case .reset:
            reset()
            return .passThrough

        case .backspace:
            if !buffer.isEmpty { buffer.removeLast() }
            return .passThrough

        case .space:
            return finishWord(with: .space)
        case .return:
            return finishWord(with: .return)
        case .tab:
            return finishWord(with: .tab)

        case .text(let text):
            return handleText(text)
        }
    }

    private mutating func handleText(_ text: String) -> EngineDecision {
        // Control characters (from function keys and the like) aren't typing.
        guard !text.isEmpty, !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
            if !text.isEmpty { reset() }
            return .passThrough
        }

        if text.count == 1, let character = text.first, Delimiter.punctuationCharacters.contains(character),
           let match = matcher.match(in: buffer, trigger: .punctuation) {
            let delimiter = Delimiter.punctuation(character)
            rememberExpansion(of: match, followedBy: delimiter)
            return .expandReplacingDelimiter(match, delimiter: delimiter)
        }

        for character in text {
            append(character)
        }
        if let match = matcher.match(in: buffer, trigger: .immediate) {
            rememberExpansion(of: match, followedBy: nil)
            return .expandAfterKeystroke(match)
        }
        return .passThrough
    }

    private mutating func finishWord(with delimiter: Delimiter) -> EngineDecision {
        if let match = matcher.match(in: buffer, trigger: delimiter.trigger) {
            rememberExpansion(of: match, followedBy: delimiter)
            return .expandReplacingDelimiter(match, delimiter: delimiter)
        }
        // Shortcuts can't contain whitespace, so only the boundary itself matters now.
        buffer = [delimiter.boundary]
        return .passThrough
    }

    private mutating func append(_ character: Character) {
        buffer.append(character)
        let capacity = matcher.maxShortcutLength + 1
        if buffer.count > capacity {
            buffer.removeFirst(buffer.count - capacity)
        }
    }

    /// After an expansion the text before the caret is the snippet's ending,
    /// which decides whether a shortcut typed right after sits on a boundary.
    private mutating func rememberExpansion(of match: ExpansionMatch, followedBy delimiter: Delimiter?) {
        if let delimiter {
            buffer = [delimiter.boundary]
        } else {
            buffer = match.entry.content.last.map { [$0] } ?? []
        }
    }
}
