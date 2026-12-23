import SwiftUI

/// Right-click menu for one or more snippets.
struct SnippetContextMenu: View {
    let ids: Set<UUID>
    let model: LibraryModel
    let groups: [SnippetGroup]

    var body: some View {
        if ids.isEmpty {
            if !model.isShowingTrash {
                Button("New Snippet", action: model.newSnippet)
            }
        } else if model.isShowingTrash {
            Button("Restore", systemImage: Symbol.restore) { model.restore(ids) }
            Divider()
            Button("Delete Permanently…", systemImage: Symbol.trash, role: .destructive) { model.delete(ids) }
        } else {
            liveSnippetMenu
        }
    }

    @ViewBuilder
    private var liveSnippetMenu: some View {
        let snippets = model.selectedSnippets(ids)
        let allFavorite = snippets.allSatisfy(\.isFavorite)
        let allEnabled = snippets.allSatisfy(\.isEnabled)

        if ids.count == 1 {
            Button("Edit") { model.focusEditor(for: ids) }
            Divider()
        }
        Button("Copy Content", systemImage: Symbol.copy) { model.copyContent(of: ids) }
        Button("Copy Shortcut") { model.copyShortcut(of: ids) }
            .disabled(snippets.allSatisfy { $0.shortcut.isEmpty })
        Divider()
        Button("Duplicate", systemImage: Symbol.duplicate) { model.duplicate(ids) }
        MoveToGroupMenu(groups: groups) { groupID in
            model.move(ids, toGroupWithID: groupID)
        }
        Divider()
        Button(allFavorite ? "Remove from Favorites" : "Add to Favorites",
               systemImage: allFavorite ? Symbol.favoriteFilled : Symbol.favorites) {
            model.setFavorite(!allFavorite, for: ids)
        }
        Button(allEnabled ? "Disable" : "Enable",
               systemImage: allEnabled ? Symbol.disable : Symbol.enable) {
            model.setEnabled(!allEnabled, for: ids)
        }
        Divider()
        Button("Move to Trash", systemImage: Symbol.trash) { model.delete(ids) }
    }
}

/// "Move to Group" submenu, shared by the context menu, editor and menu bar.
struct MoveToGroupMenu: View {
    let groups: [SnippetGroup]
    let move: (UUID?) -> Void

    var body: some View {
        Menu("Move to Group", systemImage: Symbol.group) {
            Button("No Group") { move(nil) }
            if !groups.isEmpty {
                Divider()
                ForEach(groups) { group in
                    Button(group.name) { move(group.id) }
                }
            }
        }
    }
}
