import SwiftUI
import TypioCore

/// What the browser can do with the selected snippet.
struct SnippetBrowserActions {
    var insert: (UUID) -> Void
    var copy: (UUID) -> Void
    var edit: (UUID) -> Void
    var dismiss: () -> Void
}

/// Every snippet at a glance: the library's groups on the left, the selected
/// snippet's full text on the right. Everything works from the keyboard.
struct SnippetBrowserView: View {
    @Bindable var model: SnippetBrowserModel
    let actions: SnippetBrowserActions

    @FocusState private var isFilterFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            filterField
            Divider().opacity(0.6)
            HStack(spacing: 0) {
                list
                    .frame(width: SnippetBrowserLayout.listWidth)
                Divider().opacity(0.6)
                SnippetBrowserDetail(record: model.selected)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider().opacity(0.6)
            footer
        }
        .frame(width: SnippetBrowserLayout.width, height: SnippetBrowserLayout.height)
        .floatingGlass(in: .rect(cornerRadius: SnippetBrowserLayout.cornerRadius))
        .onChange(of: model.focusRequest, initial: true) { isFilterFocused = true }
    }

    private var filterField: some View {
        HStack(spacing: Spacing.large) {
            Image(systemName: "text.page.badge.magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Filter Snippets", text: $model.query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($isFilterFocused)
                .onSubmit { if let id = model.selection { actions.insert(id) } }
                .onKeyPress(.upArrow) { model.moveSelection(by: -1); return .handled }
                .onKeyPress(.downArrow) { model.moveSelection(by: 1); return .handled }
                .onKeyPress(.escape) { actions.dismiss(); return .handled }
                .onKeyPress(phases: .down, action: handleCommand)
                .accessibilityLabel("Filter snippets")
            Text(model.count == 1 ? String(localized: "1 snippet") : String(localized: "\(model.count) snippets"))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Spacing.xxLarge)
        .frame(height: SnippetBrowserLayout.filterHeight)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.xxSmall, pinnedViews: .sectionHeaders) {
                    ForEach(model.sections) { section in
                        Section {
                            ForEach(section.snippets, id: \.id) { record in
                                BrowserRow(record: record, isSelected: record.id == model.selection)
                                    .id(record.id)
                                    .contentShape(.rect)
                                    .onTapGesture(count: 2) { actions.insert(record.id) }
                                    .onTapGesture { model.selection = record.id }
                            }
                        } header: {
                            Text(section.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                                .padding(.horizontal, Spacing.large)
                                .padding(.vertical, Spacing.xSmall)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.bar)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                }
                .padding(.vertical, Spacing.small)
                .padding(.horizontal, Spacing.small)
            }
            .scrollIndicators(.automatic)
            .overlay {
                if model.sections.isEmpty {
                    Text(model.query.isEmpty ? "No snippets yet" : "No snippets match “\(model.query)”")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: model.selection) { _, selection in
                guard let selection else { return }
                proxy.scrollTo(selection)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: Spacing.xLarge) {
            KeyHint(keys: "↩", title: "Insert")
            KeyHint(keys: "⌘C", title: "Copy")
            KeyHint(keys: "⌘E", title: "Edit")
            KeyHint(keys: "↑↓", title: "Move")
            Spacer()
            KeyHint(keys: "esc", title: "Close")
        }
        .padding(.horizontal, Spacing.xxLarge)
        .frame(height: SnippetBrowserLayout.footerHeight)
    }

    private func handleCommand(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers == .command, let selection = model.selection else { return .ignored }
        switch press.characters.lowercased() {
        case "c": actions.copy(selection)
        case "e": actions.edit(selection)
        default: return .ignored
        }
        return .handled
    }
}

private struct BrowserRow: View {
    let record: SnippetRecord
    let isSelected: Bool

    var body: some View {
        HStack(spacing: Spacing.medium) {
            Text(record.displayName)
                .lineLimit(1)
                .foregroundStyle(record.isEnabled ? .primary : .secondary)
            if record.isFavorite {
                Image(systemName: Symbol.favoriteFilled)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: Spacing.medium)
            Text(record.shortcut)
                .font(Typography.rowShortcut)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, Spacing.large)
        .frame(height: SnippetBrowserLayout.rowHeight)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.2))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(record.displayName), \(record.shortcut)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The selected snippet in full: name, shortcut, group, and all of its text,
/// with `{{variables}}` set off so they read as placeholders.
private struct SnippetBrowserDetail: View {
    let record: SnippetRecord?

    var body: some View {
        if let record {
            VStack(alignment: .leading, spacing: Spacing.large) {
                VStack(alignment: .leading, spacing: Spacing.small) {
                    Text(record.displayName)
                        .font(.title3.weight(.semibold))
                        .textSelection(.enabled)
                    HStack(spacing: Spacing.medium) {
                        if !record.shortcut.isEmpty {
                            Text(record.shortcut)
                                .font(Typography.fieldShortcut)
                                .padding(.horizontal, Spacing.small)
                                .padding(.vertical, Spacing.xxSmall)
                                .background(.quaternary, in: .rect(cornerRadius: 5))
                        }
                        if !record.isEnabled {
                            Text("Off").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                Divider()
                ScrollView {
                    Text(Self.highlighted(record.content))
                        .font(.body)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                if !record.notes.isEmpty {
                    Text(record.notes)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            .padding(Spacing.xxLarge)
        } else {
            Text("No Snippet Selected")
                .font(Typography.placeholderTitle)
                .foregroundStyle(.tertiary)
        }
    }

    static func highlighted(_ content: String) -> AttributedString {
        guard !content.isEmpty else {
            var empty = AttributedString(String(localized: "No content"))
            empty.foregroundColor = .secondary
            return empty
        }
        var text = AttributedString(content)
        for token in VariableTokenizer.tokens(in: content) {
            guard let range = Range(token.range, in: content),
                  let lower = AttributedString.Index(range.lowerBound, within: text),
                  let upper = AttributedString.Index(range.upperBound, within: text) else { continue }
            text[lower..<upper].foregroundColor = token.variable == nil ? .secondary : .accentColor
            text[lower..<upper].font = .system(.body, design: .monospaced)
        }
        return text
    }
}

enum SnippetBrowserLayout {
    static let width: CGFloat = 860
    static let height: CGFloat = 560
    static let listWidth: CGFloat = 330
    static let cornerRadius: CGFloat = 22
    static let filterHeight: CGFloat = 56
    static let footerHeight: CGFloat = 34
    static let rowHeight: CGFloat = 30
}
