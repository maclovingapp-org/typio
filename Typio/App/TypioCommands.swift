import AppKit
import MaclovingKit
import SwiftUI

/// What the menu bar needs to know about the library window's state.
///
/// Published as a focused scene value: SwiftUI re-evaluates commands when a
/// focused value changes, which it doesn't do for model properties read directly.
struct LibraryCommandState: Equatable {
    struct GroupItem: Equatable, Identifiable {
        let id: UUID
        let name: String
    }

    var hasSelection = false
    var isShowingTrash = false
    var allFavorite = false
    var allEnabled = false
    var groups: [GroupItem] = []
}

extension FocusedValues {
    @Entry var libraryCommandState: LibraryCommandState?
}

/// Menu bar commands. Typio has a single library window, so actions go
/// straight to its model; enablement and titles come from the focused state.
struct TypioCommands: Commands {
    let model: LibraryModel
    let coordinator: AppCoordinator
    @FocusedValue(\.libraryCommandState) private var state

    var body: some Commands {
        MaclovingAboutCommand()

        CommandGroup(after: .appInfo) {
            if let macloving = coordinator.updater.macloving {
                UpdateMenuItems(updates: macloving.updates)
            }
        }

        // The sidebar is always visible, so there's no Hide Sidebar item.
        CommandGroup(replacing: .sidebar) {}

        CommandGroup(replacing: .newItem) {
            Button("New Snippet", action: model.newSnippet)
                .keyboardShortcut("n")
            Button("New Group", action: model.newGroup)
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .help) {
            Button("Welcome to Typio", action: coordinator.showOnboarding)
            if let website = URL(string: "https://macloving.app/apps/typio") {
                Link("Typio Website", destination: website)
            }
            if let macloving = coordinator.updater.macloving {
                Link("Report a Problem…", destination: macloving.baseURL.appending(path: "support"))
            }
        }

        CommandGroup(replacing: .importExport) {
            Button("Import Snippets…", action: coordinator.importLibrary)
            Button("Export All Snippets…", action: coordinator.exportAll)
            Button("Export Selected Snippets…", action: coordinator.exportSelected)
                .disabled(!(state?.hasSelection ?? false))
        }

        CommandGroup(after: .textEditing) {
            Button("Search Snippets", action: model.focusSearch)
                .keyboardShortcut("f")
                .disabled(state == nil)
        }

        CommandMenu("Snippet") {
            Button("Quick Search") { coordinator.quickSearch.show() }
            Divider()
            SnippetMenuItems(model: model, state: state ?? LibraryCommandState())
        }
    }
}

/// Check for Updates… and the opt-in beta channel, from Macloving.
private struct UpdateMenuItems: View {
    @ObservedObject var updates: MaclovingUpdates

    var body: some View {
        Button("Check for Updates…", action: updates.checkForUpdates)
        Toggle("Get Beta Updates", isOn: $updates.betaUpdates)
    }
}

private struct SnippetMenuItems: View {
    let model: LibraryModel
    let state: LibraryCommandState

    var body: some View {
        let canEdit = state.hasSelection && !state.isShowingTrash

        Button("Duplicate") { model.duplicate() }
            .keyboardShortcut("d")
            .disabled(!canEdit)

        Divider()

        Button(state.allFavorite ? "Remove from Favorites" : "Add to Favorites") {
            model.setFavorite(!state.allFavorite)
        }
        .disabled(!canEdit)

        Button(state.allEnabled ? "Disable" : "Enable") {
            model.setEnabled(!state.allEnabled)
        }
        .disabled(!canEdit)

        Menu("Move to Group") {
            Button("No Group") { model.move(toGroupWithID: nil) }
            if !state.groups.isEmpty {
                Divider()
                ForEach(state.groups) { group in
                    Button(group.name) { model.move(toGroupWithID: group.id) }
                }
            }
        }
        .disabled(!canEdit)

        Divider()

        Button("Copy Content") { model.copyContent() }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(!state.hasSelection)

        Divider()

        if state.isShowingTrash {
            Button("Restore") { model.restore() }
                .disabled(!state.hasSelection)
            Button("Delete Permanently…") { model.delete() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!state.hasSelection)
        } else {
            Button("Move to Trash") { model.delete() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!state.hasSelection)
        }
    }
}

/// Keeps menu item enablement in sync for keyboard shortcuts.
///
/// SwiftUI rebuilds menu items when a menu is about to open, so a menu's
/// items can keep the enabled state from launch until the user opens it.
/// Key equivalents check those stale flags, which makes ⌘D and friends
/// silently do nothing. Asking each menu to update whenever the command
/// state changes keeps shortcuts and visible menus consistent.
@MainActor
enum MenuBarRefresher {
    static func refresh() {
        for item in NSApp.mainMenu?.items ?? [] {
            guard let menu = item.submenu else { continue }
            menu.delegate?.menuNeedsUpdate?(menu)
        }
    }
}
