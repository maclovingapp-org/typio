import SwiftUI

/// What the panel can do with the selected snippet.
struct QuickSearchActions {
    var insert: (UUID) -> Void
    var copy: (UUID) -> Void
    var edit: (UUID) -> Void
    var toggleFavorite: (UUID) -> Void
    var dismiss: () -> Void
}

/// The Quick Search panel: a search field over a short list of results,
/// on Liquid Glass. Everything works from the keyboard.
struct QuickSearchView: View {
    @Bindable var model: QuickSearchModel
    let actions: QuickSearchActions

    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchField
            if !model.results.isEmpty {
                Divider().opacity(0.6)
                results
            } else if !model.query.isEmpty {
                Divider().opacity(0.6)
                Text("No snippets match “\(model.query)”")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: QuickSearchLayout.emptyHeight)
            }
            Divider().opacity(0.6)
            footer
        }
        .frame(width: QuickSearchLayout.width)
        .floatingGlass(in: .rect(cornerRadius: QuickSearchLayout.cornerRadius))
        .onChange(of: model.focusRequest, initial: true) { isSearchFocused = true }
    }

    private var searchField: some View {
        HStack(spacing: Spacing.large) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search Snippets", text: $model.query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($isSearchFocused)
                .onSubmit(insertSelection)
                .onKeyPress(.upArrow) { model.moveSelection(by: -1); return .handled }
                .onKeyPress(.downArrow) { model.moveSelection(by: 1); return .handled }
                .onKeyPress(.escape) { actions.dismiss(); return .handled }
                .onKeyPress(phases: .down, action: handleCommand)
                .accessibilityLabel("Search snippets")
        }
        .padding(.horizontal, Spacing.xxLarge)
        .frame(height: QuickSearchLayout.searchHeight)
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Spacing.xxSmall) {
                    ForEach(model.results) { item in
                        QuickSearchRow(item: item, isSelected: item.id == model.selection)
                            .id(item.id)
                            .contentShape(.rect)
                            .onTapGesture { actions.insert(item.id) }
                            .onHover { hovering in if hovering { model.selection = item.id } }
                    }
                }
                .padding(Spacing.medium)
            }
            .scrollIndicators(.never)
            .frame(height: QuickSearchLayout.resultsHeight(for: model.results.count))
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
            KeyHint(keys: "⌘F", title: "Favorite")
            Spacer()
            KeyHint(keys: "esc", title: "Close")
        }
        .padding(.horizontal, Spacing.xxLarge)
        .frame(height: QuickSearchLayout.footerHeight)
    }

    private func insertSelection() {
        if let selection = model.selection { actions.insert(selection) }
    }

    private func handleCommand(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers == .command, let selection = model.selection else { return .ignored }
        switch press.characters.lowercased() {
        case "c": actions.copy(selection)
        case "e": actions.edit(selection)
        case "f": actions.toggleFavorite(selection)
        default: return .ignored
        }
        return .handled
    }
}

private struct QuickSearchRow: View {
    let item: QuickSearchModel.Item
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.large) {
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                HStack(spacing: Spacing.small) {
                    Text(item.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if item.isFavorite {
                        Image(systemName: Symbol.favoriteFilled)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                Text(item.preview.isEmpty ? String(localized: "No content") : item.preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Spacing.large)
            Text(item.shortcut)
                .font(Typography.rowShortcut)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, Spacing.large)
        .frame(height: QuickSearchLayout.rowHeight)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(0.2))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name), \(item.shortcut), \(item.preview)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct KeyHint: View {
    let keys: String
    let title: LocalizedStringKey

    var body: some View {
        HStack(spacing: Spacing.xSmall) {
            Text(keys)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.quaternary, in: .rect(cornerRadius: 4))
            Text(title)
                .font(.subheadline)
        }
        .foregroundStyle(.secondary)
    }
}

/// Fixed dimensions, so the panel's height can be computed from its content.
enum QuickSearchLayout {
    static let width: CGFloat = 640
    static let cornerRadius: CGFloat = 22
    static let searchHeight: CGFloat = 58
    static let rowHeight: CGFloat = 50
    static let footerHeight: CGFloat = 34
    static let emptyHeight: CGFloat = 64
    static let maxVisibleRows = 7

    static func resultsHeight(for count: Int) -> CGFloat {
        CGFloat(min(count, maxVisibleRows)) * (rowHeight + Spacing.xxSmall) + Spacing.medium * 2
    }

    static func panelHeight(resultCount: Int, hasQuery: Bool) -> CGFloat {
        var height = searchHeight + footerHeight + 1
        if resultCount > 0 {
            height += resultsHeight(for: resultCount) + 1
        } else if hasQuery {
            height += emptyHeight + 1
        }
        return height
    }
}
