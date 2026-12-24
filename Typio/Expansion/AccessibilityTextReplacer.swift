import ApplicationServices
import Foundation

/// Replaces a just-typed shortcut through the Accessibility API.
///
/// This is Typio's preferred method: one atomic edit that apps record as a
/// single undo step, with no clipboard involved. It is only attempted in
/// native text views, and every step is verified:
///
/// 1. The text just before the caret must be exactly the typed shortcut,
///    otherwise nothing is touched (the app may have autocorrected it).
/// 2. After replacing, the new text is read back. If the app silently
///    ignored the edit, the caller falls back to pasting.
nonisolated enum AccessibilityTextReplacer {
    enum Outcome: Equatable {
        /// The shortcut was replaced.
        case replaced
        /// This element can't be edited this way; nothing was changed.
        case unsupported
        /// The text before the caret isn't the shortcut; nothing was changed.
        case mismatch
        /// A password or other secure field. Never touched.
        case secure
        /// The expansion was given up before anything changed.
        case abandoned
    }

    /// How long Typio waits on an unresponsive app before giving up.
    private static let messagingTimeout: Float = 0.25

    static func replace(typed: String, with replacement: String, caretOffset: Int?, commit: () -> Bool = { true }) -> Outcome {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, messagingTimeout)
        guard let element: AXUIElement = copyAttribute(systemWide, kAXFocusedUIElementAttribute) else {
            return .unsupported
        }
        AXUIElementSetMessagingTimeout(element, messagingTimeout)

        let role: String? = copyAttribute(element, kAXRoleAttribute)
        let subrole: String? = copyAttribute(element, kAXSubroleAttribute)
        if role == "AXSecureTextField" || subrole == (kAXSecureTextFieldSubrole as String) {
            return .secure
        }
        guard !isWebContent(element),
              isSettable(element, kAXSelectedTextAttribute),
              isSettable(element, kAXSelectedTextRangeAttribute),
              let caret = selectedRange(of: element), caret.length == 0 else {
            return .unsupported
        }

        let typedLength = typed.utf16.count
        guard caret.location >= typedLength else { return .mismatch }
        let start = caret.location - typedLength
        // With nothing typed (inserting from Quick Search) there is nothing to verify.
        if typedLength > 0 {
            guard let before = string(in: element, range: CFRange(location: start, length: typedLength)) else {
                return .unsupported
            }
            guard before == typed else { return .mismatch }
        }

        guard commit() else { return .abandoned }
        guard setSelectedRange(of: element, to: CFRange(location: start, length: typedLength)),
              AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, replacement as CFString) == .success else {
            setSelectedRange(of: element, to: caret)
            return .unsupported
        }

        let inserted = string(in: element, range: CFRange(location: start, length: replacement.utf16.count))
        if let inserted, normalizeNewlines(inserted) != normalizeNewlines(replacement), typedLength > 0,
           string(in: element, range: CFRange(location: start, length: typedLength)) == typed {
            // The app accepted the call but didn't change anything.
            setSelectedRange(of: element, to: caret)
            return .unsupported
        }

        if let caretOffset {
            setSelectedRange(of: element, to: CFRange(location: start + caretOffset, length: 0))
        }
        return .replaced
    }

    // MARK: - Helpers

    /// Web text fields go through the paste path: changing them through
    /// Accessibility skips the input events web apps rely on to notice edits.
    private static func isWebContent(_ element: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyAttributeNames(element, &names) == .success, let names = names as? [String] else {
            return false
        }
        return names.contains("AXDOMIdentifier") || names.contains("AXDOMClassList") || names.contains("AXEditableAncestor")
    }

    private static func copyAttribute<T>(_ element: AXUIElement, _ attribute: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? T
    }

    private static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    private static func selectedRange(of element: AXUIElement) -> CFRange? {
        guard let value: AXValue = copyAttribute(element, kAXSelectedTextRangeAttribute) else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value, .cfRange, &range) else { return nil }
        // Some apps say NSNotFound (Int.max) for "no caret"; adding to it would overflow.
        let sane = 0...Int(Int32.max)
        return sane.contains(range.location) && sane.contains(range.length) ? range : nil
    }

    @discardableResult
    private static func setSelectedRange(of element: AXUIElement, to range: CFRange) -> Bool {
        var range = range
        guard let value = AXValueCreate(.cfRange, &range) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    private static func string(in element: AXUIElement, range: CFRange) -> String? {
        var range = range
        guard range.location >= 0, let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        var value: CFTypeRef?
        let result = AXUIElementCopyParameterizedAttributeValue(
            element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &value
        )
        guard result == .success else { return nil }
        return value as? String
    }

    private static func normalizeNewlines(_ string: String) -> String {
        string.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}
