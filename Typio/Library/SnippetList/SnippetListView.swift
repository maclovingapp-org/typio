import SwiftData
import SwiftUI
import TypioCore

/// The middle column: snippets in the selected destination, filtered by search.
///
/// This view computes what to show; `SnippetRows` owns the list and its
/// selection. Keeping them apart means moving the selection never re-runs
/// filtering and sorting, which matters with thousands of snippets.
struct SnippetListView: View {
    @Bindable var model: LibraryModel
    let groups: [SnippetGroup]

    @AppStorage(SettingsKey.snippetSort) private var sort = SnippetSort.name
    @AppStorage(SettingsKey.snippetSortAscending) private var ascending = true
    @AppStorage(SettingsKey.defaultTrigger) private var defaultTrigger = ExpansionTrigger.default
    @AppStorage(SettingsKey.caseSensitiveShortcuts) private var caseSensitive = true

    var body: some View {
        // Sorting and conflict checks are cached until the library changes, so
        // a keystroke in the search field only filters.
        let visible = model.visibleRecords(
            in: model.sidebarSelection,
            matching: SearchQuery(model.searchText),
            // Pins only matter while searching; reading them otherwise would
            // recompute the whole list on every selection change.
            pinned: model.searchText.isEmpty ? [] : model.pinnedSnippetIDs,
            sort: sort,
            ascending: ascending
        )
        let conflicts = model.conflictingIDs(defaultTrigger: defaultTrigger, isCaseSensitive: caseSensitive)

        SnippetRows(model: model, groups: groups, records: visible, conflicts: conflicts)
        .overlay {
            if visible.isEmpty {
                SnippetListEmptyState(model: model, groups: groups)
            }
        }
        .onChange(of: visible.map(\.id), initial: true) { _, ids in
            model.visibleSnippetsDidChange(ids)
        }
    }
}

/// The list itself. Its body is cheap, so it can follow the selection.
private struct SnippetRows: View {
    @Bindable var model: LibraryModel
    let groups: [SnippetGroup]
    let records: [SnippetRecord]
    let conflicts: Set<UUID>

    @FocusState private var isFocused: Bool
    @Environment(\.appearsActive) private var appearsActive
    @State private var hasTakenInitialFocus = false

    var body: some View {
        List(selection: $model.snippetSelection) {
            ForEach(records, id: \.id) { record in
                SnippetRow(record: record, hasConflict: conflicts.contains(record.id))
                    .draggable(dragPayload(for: record))
                    // Rows use a rounded selection; separators would cut through its corners.
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .alternatingRowBackgrounds(.disabled)
        .focused($isFocused)
        .onChange(of: appearsActive, initial: true) { _, isActive in
            // Like Mail and Notes, start with the list focused so arrow keys work at once.
            // Waiting for the window to be active avoids losing the race with window setup.
            guard isActive, !hasTakenInitialFocus else { return }
            hasTakenInitialFocus = true
            Task { isFocused = true }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            SnippetContextMenu(ids: ids, model: model, groups: groups)
        } primaryAction: { ids in
            model.focusEditor(for: ids)
        }
        .onDeleteCommand { model.delete() }
    }

    /// Dragging a selected row drags the whole selection, in list order.
    /// Only built when a drag starts (`draggable` takes it lazily).
    private func dragPayload(for record: SnippetRecord) -> SnippetDragPayload {
        let selection = model.snippetSelection
        let dragged = selection.contains(record.id) ? records.filter { selection.contains($0.id) } : [record]
        return SnippetDragPayload(
            snippetIDs: dragged.map(\.id),
            text: dragged.map(\.content).joined(separator: "\n\n")
        )
    }
}
