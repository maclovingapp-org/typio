import Carbon
import CoreGraphics

/// Facts about the current keyboard input source.
///
/// Text Input Sources APIs must run on the main thread, so these values are
/// computed there and handed to the event tap as plain data.
@MainActor
enum KeyboardInputSource {
    /// True for input methods that compose text (Japanese, Chinese, Korean…).
    /// Their keystrokes are romanized input, not the final text, so shortcuts
    /// are not recognized while one is active.
    static var isComposingInputMethod: Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceType) else { return false }
        let type = Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue()
        return type == kTISTypeKeyboardInputMode
    }

    /// The virtual key code that types `character` (with ⌘ held) in the current layout.
    static func keyCode(for character: Character, fallback: CGKeyCode) -> CGKeyCode {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return fallback }
        let layoutData = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        let target = String(character)
        let commandModifier = UInt32((cmdKey >> 8) & 0xFF)

        return layoutData.withUnsafeBytes { raw -> CGKeyCode in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return fallback }
            for keyCode in 0..<128 {
                var deadKeyState: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, UInt16(keyCode), UInt16(kUCKeyActionDown), commandModifier,
                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                    &deadKeyState, characters.count, &length, &characters
                )
                if status == noErr, String(utf16CodeUnits: characters, count: length).lowercased() == target {
                    return CGKeyCode(keyCode)
                }
            }
            return fallback
        }
    }
}
