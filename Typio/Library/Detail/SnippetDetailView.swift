import SwiftUI
import TypioCore

/// The detail column: an editor, a multiple-selection summary, or nothing.
///
/// Shortcut candidates for validation depend only on the library, so they are
/// computed here; `SelectionDetail` follows the selection without redoing them.
struct SnippetDetailView: View {
    let model: LibraryModel
    let groups: [SnippetGroup]

    @AppStorage(SettingsKey.defaultTrigger) private var defaultTrigger = ExpansionTrigger.default

    var body: some View {
        SelectionDetail(
            model: model,
            groups: groups,
            shortcuts: model.shortcutCandidates(defaultTrigger: defaultTrigger)
        )
    }
}

private struct SelectionDetail: View {
    let model: LibraryModel
    let groups: [SnippetGroup]
    let shortcuts: [ShortcutCandidate]

    var body: some View {
        content
    }

    private var selectedSnippet: Snippet? {
        guard model.snippetSelection.count == 1, let id = model.snippetSelection.first else { return nil }
        return model.store.snippet(withID: id)
    }

    @ViewBuilder
    private var content: some View {
        let selection = model.snippetSelection

        if selection.count == 1, let snippet = selectedSnippet {
            SnippetEditorView(
                snippet: snippet,
                draft: model.draft(for: snippet),
                model: model,
                groups: groups,
                otherShortcuts: shortcuts.filter { $0.id != snippet.id }
            )
        } else if selection.count > 1 {
            MultipleSelectionView(model: model, groups: groups, count: selection.count)
        } else {
            Text("No Snippet Selected")
                .font(Typography.placeholderTitle)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct MultipleSelectionView: View {
    let model: LibraryModel
    let groups: [SnippetGroup]
    let count: Int

    var body: some View {
        VStack(spacing: Spacing.xLarge) {
            Text("\(count) Snippets Selected")
                .font(Typography.placeholderTitle)
                .foregroundStyle(.secondary)

            HStack(spacing: Spacing.medium) {
                if model.isShowingTrash {
                    Button("Restore") { model.restore() }
                    Button("Delete Permanently…", role: .destructive) { model.delete() }
                } else {
                    let snippets = model.selectedSnippets()
                    let allEnabled = snippets.allSatisfy(\.isEnabled)
                    Menu("Move to Group") {
                        Button("No Group") { model.move(toGroupWithID: nil) }
                        Divider()
                        ForEach(groups) { group in
                            Button(group.name) { model.move(toGroupWithID: group.id) }
                        }
                    }
                    .fixedSize()
                    Button(allEnabled ? "Disable" : "Enable") { model.setEnabled(!allEnabled) }
                    Button("Move to Trash") { model.delete() }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
