import SwiftUI
import TypioCore

/// The editor for a single snippet. Changes save automatically.
///
/// One editor is reused as the selection moves: rebuilding the text view,
/// pop-up buttons and glass bar for every arrow-key press is expensive.
struct SnippetEditorView: View {
    @Bindable var snippet: Snippet
    let draft: SnippetDraft
    let model: LibraryModel
    let groups: [SnippetGroup]
    let otherShortcuts: [ShortcutCandidate]

    @FocusState private var focusedField: LibraryModel.EditorField?
    @State private var contentController = ContentEditorController()

    var body: some View {
        VStack(spacing: 0) {
            if snippet.isInTrash {
                TrashBanner { model.restore([snippet.id]) }
            }

            SnippetEditorHeader(
                snippet: snippet,
                draft: draft,
                groups: groups,
                otherShortcuts: otherShortcuts,
                focusedField: $focusedField,
                onShortcutSubmit: contentController.focus
            )
            .disabled(snippet.isInTrash)

            Divider()
                .padding(.horizontal, Layout.Editor.horizontalInset)

            SnippetContentEditor(snippet: snippet, draft: draft, controller: contentController)
        }
        .onDisappear(perform: model.endEditing)
        .onChange(of: model.editorFocusRequest, initial: true) { _, request in
            apply(request)
        }
    }

    private func apply(_ request: LibraryModel.EditorFocusRequest?) {
        guard let request, request.snippetID == snippet.id else { return }
        model.editorFocusRequest = nil
        // Wait a run loop turn so the fields are in the window before focusing.
        Task { @MainActor in
            switch request.field {
            case .name, .shortcut: focusedField = request.field
            case .content: contentController.focus()
            }
        }
    }
}

private struct TrashBanner: View {
    let restore: () -> Void

    var body: some View {
        HStack(spacing: Spacing.medium) {
            Image(systemName: Symbol.trash)
                .foregroundStyle(.secondary)
            Text("This snippet is in the Trash and won’t expand.")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Restore", action: restore)
                .controlSize(.small)
        }
        .font(Typography.message)
        .padding(.horizontal, Layout.Editor.horizontalInset)
        .padding(.vertical, Spacing.medium)
        .background(.quaternary.opacity(0.5))
    }
}

/// Content text, placeholder and the floating variable bar.
private struct SnippetContentEditor: View {
    let snippet: Snippet
    @Bindable var draft: SnippetDraft
    let controller: ContentEditorController

    var body: some View {
        let isEditable = !snippet.isInTrash

        ZStack(alignment: .topLeading) {
            ContentTextView(
                documentID: snippet.id,
                text: $draft.content,
                isEditable: isEditable,
                bottomInset: Layout.Editor.accessoryBarClearance,
                controller: controller
            )

            if draft.content.isEmpty {
                Text("Type the text this shortcut expands to…")
                    .font(.system(size: Typography.Editor.pointSize))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, Layout.Editor.horizontalInset)
                    .padding(.top, Layout.Editor.contentVerticalInset)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottom) {
            HStack(alignment: .center) {
                if isEditable {
                    VariableInsertBar(controller: controller)
                }
                Spacer()
                Text("\(draft.content.count) characters")
                    .font(Typography.message)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .padding(.leading, Layout.Editor.horizontalInset - Spacing.small)
            .padding(.trailing, Layout.Editor.horizontalInset)
            .padding(.bottom, Spacing.large)
        }
    }
}

extension Snippet {
    /// A binding that marks the snippet as modified whenever the value changes.
    func binding<Value: Equatable & Sendable>(_ keyPath: ReferenceWritableKeyPath<Snippet, Value>) -> Binding<Value> {
        let value = Bindable(self)[dynamicMember: keyPath]
        let updatedAt = Bindable(self).updatedAt
        return Binding(
            get: { value.wrappedValue },
            set: { newValue in
                guard value.wrappedValue != newValue else { return }
                value.wrappedValue = newValue
                updatedAt.wrappedValue = .now
            }
        )
    }
}
