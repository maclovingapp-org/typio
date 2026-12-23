import SwiftData
import SwiftUI

/// The menu bar menu. Kept short on purpose: it's a quick switch and a way
/// back into Typio, not a second window.
struct MenuBarContent: View {
    let coordinator: AppCoordinator
    @Bindable var expansion: ExpansionService

    @Environment(\.openWindow) private var openWindow
    /// Only the eight shown are fetched. The menu stays live, so this query
    /// re-runs after every save; fetching everything ever used would grow
    /// with the library.
    @Query(Self.recentDescriptor) private var recentSnippets: [Snippet]

    private static var recentDescriptor: FetchDescriptor<Snippet> {
        var descriptor = FetchDescriptor<Snippet>(
            predicate: #Predicate { $0.trashedAt == nil && $0.lastUsedAt != nil },
            sortBy: [SortDescriptor(\.lastUsedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 8
        return descriptor
    }

    var body: some View {
        Toggle("Expansion Enabled", isOn: $expansion.isEnabled)
            .disabled(expansion.status == .needsPermission)
        if expansion.status == .needsPermission {
            Button("Allow Accessibility Access…", action: expansion.permission.openSystemSettings)
        }
        if expansion.status == .active, let holder = expansion.secureInputHolder {
            Text(SecureInputText.menuTitle(for: holder))
        }

        Divider()

        Button("Quick Search") { coordinator.quickSearch.show() }
            .globalShortcutHint(for: .quickSearch)
        Button("Browse Snippets") { coordinator.browser.show() }
            .globalShortcutHint(for: .browseSnippets)
        Button("New Snippet") { coordinator.newSnippet() }
            .globalShortcutHint(for: .newSnippet)
        Menu("Recent Snippets") {
            if recentSnippets.isEmpty {
                Text("No Recent Snippets")
            } else {
                ForEach(recentSnippets) { snippet in
                    Button {
                        coordinator.expansion.insert(snippetWithID: snippet.id)
                    } label: {
                        Text(snippet.shortcut.isEmpty ? snippet.displayName : "\(snippet.displayName)  \(snippet.shortcut)")
                    }
                }
            }
        }

        Divider()

        Button("Open Typio") { coordinator.showLibrary() }
        SettingsLink {
            Text("Settings…")
        }
        .keyboardShortcut(",")

        Divider()

        Button("Quit Typio") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
            .onAppear { coordinator.register(openWindow: openWindow) }
    }
}

/// The status item icon, dimmed while expansion is paused.
struct MenuBarLabel: View {
    let coordinator: AppCoordinator
    let expansion: ExpansionService
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(expansion.isExpanding ? "MenuBarIcon" : "MenuBarIconPaused")
            .accessibilityLabel(expansion.isExpanding ? "Typio" : "Typio, expansion paused")
            .onAppear { coordinator.register(openWindow: openWindow) }
    }
}

private extension View {
    /// Shows a global shortcut next to a menu item. Global shortcuts are handled
    /// by `GlobalHotKeys`; this only makes them discoverable.
    @MainActor
    func globalShortcutHint(for action: HotKeyAction) -> some View {
        modifier(GlobalShortcutHint(action: action))
    }
}

private struct GlobalShortcutHint: ViewModifier {
    let action: HotKeyAction

    func body(content: Content) -> some View {
        if let shortcut = action.hotKey?.swiftUIShortcut {
            content.keyboardShortcut(shortcut)
        } else {
            content
        }
    }
}

extension HotKey {
    /// The SwiftUI equivalent, for displaying in menus, when one exists.
    @MainActor
    var swiftUIShortcut: KeyboardShortcut? {
        let key: KeyEquivalent
        switch Int(keyCode) {
        case 49: key = .space
        case 36: key = .return
        case 48: key = .tab
        case 53: key = .escape
        case 51: key = .delete
        case 123: key = .leftArrow
        case 124: key = .rightArrow
        case 125: key = .downArrow
        case 126: key = .upArrow
        default:
            let name = KeyNames.name(for: Int(keyCode))
            guard name.count == 1, let character = name.lowercased().first else { return nil }
            key = KeyEquivalent(character)
        }
        var eventModifiers: EventModifiers = []
        let flags = modifierFlags
        if flags.contains(.command) { eventModifiers.insert(.command) }
        if flags.contains(.option) { eventModifiers.insert(.option) }
        if flags.contains(.control) { eventModifiers.insert(.control) }
        if flags.contains(.shift) { eventModifiers.insert(.shift) }
        return KeyboardShortcut(key, modifiers: eventModifiers)
    }
}
