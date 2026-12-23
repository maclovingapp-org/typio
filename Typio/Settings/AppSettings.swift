import AppKit
import SwiftUI
import TypioCore

/// `UserDefaults` keys for Typio's preferences, used with `@AppStorage`.
enum SettingsKey {
    static let appearance = "appearance"
    static let defaultTrigger = "defaultExpansionTrigger"
    static let caseSensitiveShortcuts = "caseSensitiveShortcuts"
    static let expansionEnabled = "expansionEnabled"
    static let settingsPane = "settingsPane"
    static let showMenuBarIcon = "showMenuBarIcon"
    static let openWindowAtLogin = "openWindowAtLogin"
    static let hasCompletedOnboarding = "hasCompletedOnboarding"
    static let snippetSort = "snippetSort"
    static let snippetSortAscending = "snippetSortAscending"
    static let shortcutPrefix = "shortcutPrefix"
    static let expansionSound = "expansionSound"
    static let iCloudSync = "iCloudSync"
    static let syncMode = "syncMode"
    static let syncFolderBookmark = "syncFolderBookmark"
    static let syncDeviceID = "syncDeviceID"
    static let typingStatsSeeded = "typingStatsSeeded"
}

/// The character new shortcuts start with. A leading symbol keeps shortcuts
/// from firing inside ordinary words; `;` is easy to reach and rare in prose.
enum ShortcutPrefix {
    static let `default` = ";"
    /// Examples in placeholders and messages use the chosen prefix.
    static func example(_ name: String, prefix: String) -> String {
        (prefix.isEmpty ? `default` : prefix) + name
    }
}

/// The user's choice of light, dark or system appearance.
enum AppearancePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

extension ExpansionTrigger {
    /// How the trigger reads in menus: "Immediately", "After Space"…
    var title: String {
        switch self {
        case .immediate: String(localized: "Immediately")
        case .space: String(localized: "After Space")
        case .return: String(localized: "After Return")
        case .tab: String(localized: "After Tab")
        case .punctuation: String(localized: "After Punctuation")
        }
    }

    var explanation: String {
        switch self {
        case .immediate: String(localized: "Expands as soon as you finish typing the shortcut.")
        case .space: String(localized: "Expands when you press Space after the shortcut.")
        case .return: String(localized: "Expands when you press Return after the shortcut.")
        case .tab: String(localized: "Expands when you press Tab after the shortcut.")
        case .punctuation: String(localized: "Expands when you type punctuation, such as a period or comma, after the shortcut.")
        }
    }
}

private struct AppearancePreferenceModifier: ViewModifier {
    @AppStorage(SettingsKey.appearance) private var appearance = AppearancePreference.system

    func body(content: Content) -> some View {
        content.onChange(of: appearance, initial: true) { _, newValue in
            NSApp.appearance = newValue.nsAppearance
        }
    }
}

extension View {
    /// Applies the Appearance setting app-wide. Attach to each scene's root view.
    func appliesAppearancePreference() -> some View {
        modifier(AppearancePreferenceModifier())
    }
}
