import AppKit
import Carbon.HIToolbox

/// A global keyboard shortcut, such as ⌥Space.
struct HotKey: Codable, Hashable, Sendable {
    /// Virtual key code (layout-independent position).
    var keyCode: UInt32
    /// Device-independent `NSEvent.ModifierFlags` raw value.
    var modifiers: UInt

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = UInt32(keyCode)
        self.modifiers = modifiers.intersection(Self.relevantModifiers).rawValue
    }

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        let flags = modifierFlags
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    /// Global shortcuts need a modifier, except function keys, which are free to use alone.
    var isValidGlobalShortcut: Bool {
        !modifierFlags.subtracting(.shift).isEmpty || KeyNames.isFunctionKey(Int(keyCode))
    }

    /// "⌃⌥⇧⌘K", in the order macOS menus use.
    @MainActor
    var displayString: String {
        modifierFlags.shortcutSymbols + KeyNames.name(for: Int(keyCode))
    }
}

extension NSEvent.ModifierFlags {
    /// "⌃⌥⇧⌘", in the order macOS menus use.
    var shortcutSymbols: String {
        (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
            + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

/// The actions that can have a global shortcut.
enum HotKeyAction: String, CaseIterable, Identifiable, Sendable {
    case quickSearch
    case newSnippet
    case toggleExpansion
    case browseSnippets

    var id: Self { self }

    var title: String {
        switch self {
        case .quickSearch: String(localized: "Quick Search")
        case .newSnippet: String(localized: "New Snippet")
        case .toggleExpansion: String(localized: "Pause or Resume Expansion")
        case .browseSnippets: String(localized: "Browse Snippets")
        }
    }

    var defaultHotKey: HotKey? {
        switch self {
        case .quickSearch: HotKey(keyCode: kVK_Space, modifiers: .option)
        case .browseSnippets: HotKey(keyCode: kVK_Space, modifiers: [.option, .shift])
        case .newSnippet, .toggleExpansion: nil
        }
    }

    var defaultsKey: String { "hotKey.\(rawValue)" }

    /// The configured shortcut. A shortcut the user cleared stays cleared,
    /// rather than falling back to the default.
    var hotKey: HotKey? {
        get {
            guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return defaultHotKey }
            return (try? JSONDecoder().decode(StoredHotKey.self, from: data))?.hotKey
        }
        nonmutating set {
            let data = try? JSONEncoder().encode(StoredHotKey(hotKey: newValue))
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    private struct StoredHotKey: Codable {
        var hotKey: HotKey?
    }
}

/// Human-readable key names for shortcut display.
@MainActor
enum KeyNames {
    private static let special: [Int: String] = [
        kVK_Space: String(localized: "Space"), kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞",
        kVK_PageDown: "⇟", kVK_ANSI_KeypadEnter: "⌤",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    nonisolated static func isFunctionKey(_ keyCode: Int) -> Bool {
        [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
         kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20].contains(keyCode)
    }

    static func name(for keyCode: Int) -> String {
        if let name = special[keyCode] { return name }
        return characterName(for: keyCode) ?? "#\(keyCode)"
    }

    /// The character the key types in the current layout, uppercased.
    private static func characterName(for keyCode: Int) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeyState: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState, characters.count, &length, &characters
            )
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: characters, count: length).uppercased()
        }
    }
}
