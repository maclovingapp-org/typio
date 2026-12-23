import Carbon.HIToolbox
import CoreGraphics
import TypioCore

/// Turns raw key events into the engine's vocabulary.
///
/// Anything that moves the caret or runs a command (arrows, ⌘ and ⌃
/// shortcuts, Escape, function keys) becomes `.reset`, because the text
/// before the caret is no longer what the engine remembers.
nonisolated enum KeyEventTranslator {
    static func input(for event: CGEvent) -> KeyInput {
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        if flags.contains(.maskCommand) || flags.contains(.maskControl) || functionKeyCodes.contains(keyCode) {
            return .reset
        }

        switch keyCode {
        case kVK_Space where !flags.contains(.maskAlternate):
            return .space
        case kVK_Return, kVK_ANSI_KeypadEnter:
            return flags.contains(.maskShift) || flags.contains(.maskAlternate) ? .reset : .return
        case kVK_Tab:
            return flags.contains(.maskShift) ? .reset : .tab
        case kVK_Delete:
            // Option-Delete removes a whole word, which the buffer can't mirror.
            return flags.contains(.maskAlternate) ? .reset : .backspace
        case kVK_ForwardDelete, kVK_Escape, kVK_Help,
             kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
             kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown:
            return .reset
        default:
            return .text(typedText(of: event))
        }
    }

    /// The text a keystroke produces with the current layout. Empty for dead
    /// keys, whose accent only appears once the next key is typed.
    /// Runs on every keystroke system-wide, so it uses a stack buffer rather
    /// than allocating an array each time.
    static func typedText(of event: CGEvent) -> String {
        withUnsafeTemporaryAllocation(of: UniChar.self, capacity: 8) { buffer in
            var length = 0
            event.keyboardGetUnicodeString(maxStringLength: buffer.count, actualStringLength: &length, unicodeString: buffer.baseAddress!)
            return String(utf16CodeUnits: buffer.baseAddress!, count: min(length, buffer.count))
        }
    }

    private static let functionKeyCodes: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]
}
