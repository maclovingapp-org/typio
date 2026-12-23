import SwiftUI
import TypioCore

/// The top bar while snippets are showing: the destination's title, search,
/// sorting, the selected snippet's actions, and New Snippet.
///
/// Reads the visible count from the model rather than filtering again, and leaves
/// everything that follows the selection to `SnippetBarActions`, so moving through
/// the list only redraws those few buttons.
struct SnippetTopBar: View {
    @Bindable var model: LibraryModel
    let groups: [SnippetGroup]

    @AppStorage(SettingsKey.snippetSort) private var sort = SnippetSort.name
    @AppStorage(SettingsKey.snippetSortAscending) private var ascending = true
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        let count = model.visibleSnippetIDs.count

        TopBar {
            BarTitle(title: title, subtitle: subtitle(count: count))
            Spacer(minLength: Spacing.medium)
            BarSearchField(text: $model.searchText, prompt: "Search", focus: $isSearchFocused)
            BarGroup {
                SortMenu(sort: $sort, ascending: $ascending)
            }
            SnippetBarActions(model: model, groups: groups)
            if model.isShowingTrash {
                BarGroup {
                    BarIconButton(
                        title: "Empty Trash",
                        symbol: Symbol.trash,
                        help: "Permanently delete everything in the Trash"
                    ) { model.isConfirmingEmptyTrash = true }
                    .disabled(count == 0)
                }
            } else {
                Button(action: model.newSnippet) {
                    Label("New Snippet", systemImage: Symbol.newSnippet)
                        .font(.body.weight(.medium))
                        // The button style adds 9 pt around its label.
                        .frame(height: Layout.TopBar.controlHeight - 9)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .fixedSize()
                .help("Create a new snippet (⌘N)")
            }
        }
        .onChange(of: model.searchFocusRequest) {
            isSearchFocused = true
        }
    }

    private var title: String {
        switch model.sidebarSelection {
        case .all, .stats, nil: String(localized: "All Snippets")
        case .favorites: String(localized: "Favorites")
        case .trash: String(localized: "Trash")
        case .group(let id): groups.first { $0.id == id }?.name ?? String(localized: "Group")
        }
    }

    private func subtitle(count: Int) -> String {
        count == 1 ? String(localized: "1 Snippet") : String(localized: "\(count) Snippets")
    }
}

/// The top bar while Stats is showing.
struct StatsTopBar: View {
    @Bindable var model: LibraryModel

    var body: some View {
        TopBar {
            BarTitle(title: String(localized: "Stats"), subtitle: String(localized: "Typing Saved"))
            Spacer(minLength: Spacing.medium)
            BarGroup {
                BarMenu(title: "More", symbol: Symbol.more, help: "More stats actions") {
                    Button("Reset Stats…", role: .destructive) { model.isConfirmingStatsReset = true }
                        .disabled(model.stats.insights().isEmpty)
                }
            }
        }
    }
}

/// Actions for the selected snippet. Always present, even with no selection, so
/// the bar never rearranges itself as the selection changes; items simply disable.
private struct SnippetBarActions: View {
    let model: LibraryModel
    let groups: [SnippetGroup]

    private var snippet: Snippet? {
        guard model.snippetSelection.count == 1, let id = model.snippetSelection.first else { return nil }
        return model.store.snippet(withID: id)
    }

    var body: some View {
        let snippet = snippet

        BarGroup {
            if let snippet, snippet.isInTrash {
                BarIconButton(title: "Restore", symbol: Symbol.restore, help: "Restore this snippet") {
                    model.restore([snippet.id])
                }
            } else {
                let isFavorite = snippet?.isFavorite ?? false
                BarIconButton(
                    title: isFavorite ? "Remove from Favorites" : "Add to Favorites",
                    symbol: isFavorite ? Symbol.favoriteFilled : Symbol.favorites,
                    help: isFavorite ? "Remove from Favorites" : "Add to Favorites"
                ) {
                    if let snippet { model.setFavorite(!isFavorite, for: [snippet.id]) }
                }
                .disabled(snippet == nil)

                BarMenu(title: "More", symbol: Symbol.more, help: "More actions") {
                    if let snippet {
                        Button("Duplicate", systemImage: Symbol.duplicate) { model.duplicate([snippet.id]) }
                        Button("Copy Content", systemImage: Symbol.copy) { model.copyContent(of: [snippet.id]) }
                        Button("Copy Shortcut") { model.copyShortcut(of: [snippet.id]) }
                            .disabled(snippet.shortcut.isEmpty)
                        MoveToGroupMenu(groups: groups) { model.move([snippet.id], toGroupWithID: $0) }
                        Divider()
                        Button("Move to Trash", systemImage: Symbol.trash) { model.delete([snippet.id]) }
                    }
                }
                .disabled(snippet == nil)
            }
        }
    }
}

private struct SortMenu: View {
    @Binding var sort: SnippetSort
    @Binding var ascending: Bool

    var body: some View {
        BarMenu(title: "Sort", symbol: Symbol.sort, help: "Sort snippets") {
            Picker("Sort By", selection: $sort) {
                ForEach(SnippetSort.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.inline)

            Picker("Order", selection: $ascending) {
                Text(isDateSort ? "Oldest First" : "Ascending").tag(true)
                Text(isDateSort ? "Newest First" : "Descending").tag(false)
            }
            .pickerStyle(.inline)
        }
        .onChange(of: sort) { _, newSort in
            ascending = newSort.defaultAscending
        }
    }

    private var isDateSort: Bool {
        sort == .dateCreated || sort == .dateModified
    }
}
