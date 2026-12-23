import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Posts the keystrokes Typio uses to edit text in other apps.
///
/// Every event carries `marker` in its source user data so Typio's own event
/// tap recognizes and ignores it. A private event source keeps modifier keys
/// the user happens to be holding from leaking into these events.
nonisolated struct SyntheticKeyboard: Sendable {
    /// Arbitrary constant identifying Typio's synthetic events ("TYPIO" in ASCII).
    static let marker: Int64 = 0x5459_5049_4F

    static func isSynthetic(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }

    /// Key code for "v" in the current layout, so ⌘V is ⌘V on Dvorak or AZERTY too.
    var pasteKeyCode: CGKeyCode = CGKeyCode(kVK_ANSI_V)

    private func makeSource() -> CGEventSource? {
        let source = CGEventSource(stateID: .privateState)
        source?.userData = Self.marker
        return source
    }

    func press(_ keyCode: CGKeyCode, flags: CGEventFlags = [], times: Int = 1) {
        guard times > 0, let source = makeSource() else { return }
        for _ in 0..<times {
            for isDown in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: isDown) else { continue }
                event.flags = flags
                event.post(tap: .cghidEventTap)
            }
        }
    }

    /// Types short text directly. Used only for single characters Typio held
    /// back; snippets themselves are pasted or inserted through Accessibility.
    func type(_ text: String) {
        guard let source = makeSource() else { return }
        let units = Array(text.utf16)
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown) else { continue }
            event.flags = []
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            event.post(tap: .cghidEventTap)
        }
    }

    func deleteBackward(_ count: Int) {
        press(CGKeyCode(kVK_Delete), times: count)
    }

    func paste() {
        press(pasteKeyCode, flags: .maskCommand)
    }

    /// Re-sends a keystroke the user typed while an expansion was in progress.
    /// These aren't marked: they're the user's typing and should be seen by the engine.
    static func replay(_ event: CGEvent) {
        event.post(tap: .cghidEventTap)
        if let keyUp = event.copy() {
            keyUp.type = .keyUp
            keyUp.post(tap: .cghidEventTap)
        }
    }
}
