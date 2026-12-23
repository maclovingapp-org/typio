import SwiftData
import SwiftUI
import TypioCore

/// Name, enabled switch and the snippet's properties above the content.
struct SnippetEditorHeader: View {
    @Bindable var snippet: Snippet
    @Bindable var draft: SnippetDraft
    let groups: [SnippetGroup]
    let otherShortcuts: [ShortcutCandidate]
    var focusedField: FocusState<LibraryModel.EditorField?>.Binding
    let onShortcutSubmit: () -> Void

    @AppStorage(SettingsKey.defaultTrigger) private var defaultTrigger = ExpansionTrigger.default
    @AppStorage(SettingsKey.caseSensitiveShortcuts) private var caseSensitive = true
    @AppStorage(SettingsKey.shortcutPrefix) private var shortcutPrefix = ShortcutPrefix.default

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xLarge) {
            titleRow
            properties
        }
        .padding(.horizontal, Layout.Editor.horizontalInset)
        .padding(.top, Layout.Editor.topInset)
        .padding(.bottom, Spacing.xLarge)
        // Discrete settings save immediately so expansion reflects them at once.
        .onChange(of: snippet.isEnabled) { saveSnippet() }
        .onChange(of: snippet.triggerOverrideRaw) { saveSnippet() }
        .onChange(of: snippet.group?.id) { saveSnippet() }
        .onChange(of: focusedField.wrappedValue == .shortcut) { _, isEditing in
            if isEditing {
                draft.beginShortcutEditing(prefix: shortcutPrefix)
            } else {
                draft.endShortcutEditing()
            }
        }
    }

    private func saveSnippet() {
        snippet.modelContext?.saveChanges()
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.large) {
            TextField("Name", text: $draft.name, prompt: Text("Untitled Snippet"), axis: .vertical)
                .textFieldStyle(.plain)
                .font(Typography.editorTitle)
                .lineLimit(1...3)
                .focused(focusedField, equals: .name)
                .onSubmit { focusedField.wrappedValue = .shortcut }

            if !snippet.isInTrash {
                enabledToggle
            }
        }
    }

    private var enabledToggle: some View {
        Toggle(isOn: snippet.binding(\.isEnabled)) {
            Text(snippet.isEnabled ? "Enabled" : "Disabled")
                .font(Typography.message)
                .foregroundStyle(.secondary)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .help(snippet.isEnabled ? "Turn off to stop this snippet expanding" : "Turn on to let this snippet expand")
    }

    private var properties: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.large, verticalSpacing: Spacing.medium) {
            GridRow {
                PropertyLabel("Shortcut")
                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                    TextField("Shortcut", text: $draft.shortcut, prompt: Text(verbatim: ShortcutPrefix.example("email", prefix: shortcutPrefix)))
                        .font(Typography.fieldShortcut)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .frame(maxWidth: Layout.Editor.fieldMaxWidth)
                        .focused(focusedField, equals: .shortcut)
                        .onSubmit(onShortcutSubmit)
                    if let issue {
                        ShortcutIssueMessage(issue: issue)
                    }
                }
            }

            GridRow {
                PropertyLabel("Group")
                Picker("Group", selection: groupBinding) {
                    Text("None").tag(UUID?.none)
                    if !groups.isEmpty {
                        Divider()
                        ForEach(groups) { group in
                            Text(group.name).tag(UUID?.some(group.id))
                        }
                    }
                }
                .labelsHidden()
                .fixedSize()
            }

            GridRow {
                PropertyLabel("Expands")
                Picker("Expands", selection: snippet.binding(\.triggerOverride)) {
                    Text("\(defaultTrigger.title) (Default)").tag(ExpansionTrigger?.none)
                    Divider()
                    ForEach(ExpansionTrigger.allCases, id: \.self) { trigger in
                        Text(trigger.title).tag(ExpansionTrigger?.some(trigger))
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help(snippet.effectiveTrigger(default: defaultTrigger).explanation)
            }

            GridRow {
                PropertyLabel("Notes")
                TextField("Notes", text: $draft.notes, prompt: Text("Optional"), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .frame(maxWidth: Layout.Editor.fieldMaxWidth)
            }
        }
    }

    private var issue: ShortcutIssue? {
        // Nothing to warn about until something is typed after the automatic prefix.
        if draft.committedShortcut.isEmpty, !draft.shortcut.isEmpty { return nil }
        var candidate = snippet.shortcutCandidate(defaultTrigger: defaultTrigger)
        candidate.shortcut = draft.shortcut
        return ShortcutValidator(isCaseSensitive: caseSensitive)
            .issues(for: candidate, among: otherShortcuts)
            .first
    }

    private var groupBinding: Binding<UUID?> {
        Binding(
            get: { snippet.group?.id },
            set: { id in
                guard snippet.group?.id != id else { return }
                snippet.group = groups.first { $0.id == id }
                snippet.touch()
            }
        )
    }
}

private struct PropertyLabel: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(Typography.fieldLabel)
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.trailing)
    }
}
