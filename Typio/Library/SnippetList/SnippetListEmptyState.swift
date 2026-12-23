import SwiftUI

/// What the list shows when there's nothing in it.
struct SnippetListEmptyState: View {
    let model: LibraryModel
    let groups: [SnippetGroup]

    var body: some View {
        if !model.searchText.isEmpty {
            ContentUnavailableView.search(text: model.searchText)
        } else {
            switch model.sidebarSelection {
            case .trash:
                ContentUnavailableView {
                    Label("Trash Is Empty", systemImage: Symbol.trash)
                } description: {
                    Text("Deleted snippets stay here until you empty the Trash.")
                }
            case .favorites:
                ContentUnavailableView {
                    Label("No Favorites", systemImage: Symbol.favorites)
                } description: {
                    Text("Add snippets you use often to Favorites.")
                }
            case .group(let id):
                ContentUnavailableView {
                    Label("No Snippets in \(groups.first { $0.id == id }?.name ?? "")", systemImage: Symbol.group)
                } description: {
                    Text("Create a snippet here, or drag snippets into this group.")
                } actions: {
                    Button("New Snippet", action: model.newSnippet)
                }
            case .all, .stats, nil:
                ContentUnavailableView {
                    Label("No Snippets Yet", systemImage: Symbol.allSnippets)
                } description: {
                    Text("Create a shortcut for something you type often.")
                } actions: {
                    Button("New Snippet", action: model.newSnippet)
                }
            }
        }
    }
}
