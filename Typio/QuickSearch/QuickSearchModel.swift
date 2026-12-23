import Foundation
import Observation
import TypioCore

/// Results and selection for Quick Search.
///
/// Snippets are copied into lightweight values when the panel opens, so
/// typing a query never touches the database.
@MainActor
@Observable
final class QuickSearchModel {
    struct Item: Identifiable, Hashable {
        let id: UUID
        let name: String
        let shortcut: String
        let content: String
        let groupName: String
        var isFavorite: Bool

        /// Computed when shown: only the visible results need it.
        var preview: String { SnippetPreview.make(from: content) }
    }

    var query = "" {
        didSet { if query != oldValue { refresh() } }
    }
    private(set) var results: [Item] = []
    var selection: UUID?
    /// Bumped to move keyboard focus to the search field.
    private(set) var focusRequest = 0

    static let resultLimit = 50

    @ObservationIgnored private var items: [UUID: Item] = [:]
    @ObservationIgnored private var index = SnippetSearchIndex<UUID>([])
    @ObservationIgnored private var suggestedOrder: [UUID] = []
    /// Called whenever the results change, so the panel can fit them.
    @ObservationIgnored var onResultsChange: (() -> Void)?

    /// Loads the library. Favorites come first, then what you used recently.
    ///
    /// Built from the library index's plain records and its already-folded
    /// search text, so opening Quick Search reads nothing from SwiftData and
    /// folds only snippets that changed since they were last searched.
    func load(_ records: [SnippetRecord], library: LibraryIndex) {
        let live = records.filter { !$0.isInTrash }

        // A synced library can briefly hold two copies of one snippet; keep the first.
        items = Dictionary(live.map { record in
            (record.id, Item(
                id: record.id,
                name: record.displayName,
                shortcut: record.shortcut,
                content: record.content,
                groupName: library.groupName(for: record.groupID),
                isFavorite: record.isFavorite
            ))
        }, uniquingKeysWith: { first, _ in first })
        index = SnippetSearchIndex(prepared: live.map { (id: $0.id, fields: library.searchFields(for: $0)) })
        suggestedOrder = live.sorted(by: Self.suggestionOrder).map(\.id)
        query = ""
        refresh()
        focusRequest += 1
    }

    private static func suggestionOrder(_ lhs: SnippetRecord, _ rhs: SnippetRecord) -> Bool {
        if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite }
        switch (lhs.lastUsedAt, rhs.lastUsedAt) {
        case let (left?, right?) where left != right: return left > right
        case (_?, nil): return true
        case (nil, _?): return false
        default: return lhs.nameKey.lexicographicallyPrecedes(rhs.nameKey)
        }
    }

    func refresh() {
        let ids = query.trimmingCharacters(in: .whitespaces).isEmpty
            ? Array(suggestedOrder.prefix(Self.resultLimit))
            : index.search(query, limit: Self.resultLimit)
        results = ids.compactMap { items[$0] }
        if selection == nil || !results.contains(where: { $0.id == selection }) {
            selection = results.first?.id
        }
        onResultsChange?()
    }

    /// Starts a new search over the snippets already loaded.
    func reset() {
        query = ""
        selection = nil
        refresh()
        focusRequest += 1
    }

    func moveSelection(by offset: Int) {
        guard !results.isEmpty else { return }
        let current = results.firstIndex { $0.id == selection } ?? 0
        let next = min(max(current + offset, 0), results.count - 1)
        selection = results[next].id
    }

    func setFavorite(_ isFavorite: Bool, for id: UUID) {
        items[id]?.isFavorite = isFavorite
        if let row = results.firstIndex(where: { $0.id == id }) {
            results[row].isFavorite = isFavorite
        }
    }
}
