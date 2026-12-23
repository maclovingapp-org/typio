import Foundation
import Observation
import TypioCore

/// Every snippet, grouped the way the library is, with a filter and a
/// selection that the keyboard moves.
///
/// Built from the library index's plain records and folded search text, so
/// opening and filtering never read SwiftData.
@MainActor
@Observable
final class SnippetBrowserModel {
    struct Section: Identifiable, Equatable {
        /// The group's id, or nil for snippets in no group.
        let id: UUID?
        let title: String
        let snippets: [SnippetRecord]
    }

    var query = "" {
        didSet { if query != oldValue { refresh() } }
    }
    private(set) var sections: [Section] = []
    var selection: UUID?
    /// Bumped to put keyboard focus in the filter field.
    private(set) var focusRequest = 0

    @ObservationIgnored private var all: [Section] = []
    @ObservationIgnored private var library: LibraryIndex?

    /// The snippet whose full text is shown.
    var selected: SnippetRecord? {
        guard let selection else { return nil }
        for section in sections {
            if let record = section.snippets.first(where: { $0.id == selection }) { return record }
        }
        return nil
    }

    var count: Int { sections.reduce(0) { $0 + $1.snippets.count } }

    /// Loads the library: groups in their sidebar order, then snippets in no
    /// group, each sorted by name. The Trash isn't shown.
    func load(_ records: [SnippetRecord], groups: [(id: UUID, name: String)], library: LibraryIndex) {
        self.library = library
        let live = records.filter { !$0.isInTrash }
        let byGroup = Dictionary(grouping: live, by: \.groupID)
        let sorted = { (records: [SnippetRecord]) in
            SnippetSort.name.sorted(records, ascending: true)
        }
        var sections = groups.compactMap { group -> Section? in
            guard let members = byGroup[group.id], !members.isEmpty else { return nil }
            return Section(id: group.id, title: group.name, snippets: sorted(members))
        }
        // Snippets whose group isn't known (or that have none) go last.
        let known = Set(groups.map(\.id))
        let ungrouped = live.filter { $0.groupID.map { !known.contains($0) } ?? true }
        if !ungrouped.isEmpty {
            sections.append(Section(id: nil, title: String(localized: "No Group"), snippets: sorted(ungrouped)))
        }
        all = sections
        query = ""
        refresh()
        focusRequest += 1
    }

    /// Starts a new search over what's already loaded.
    func reset() {
        query = ""
        refresh()
        focusRequest += 1
    }

    func refresh() {
        let folded = FoldedQuery(SearchQuery(query))
        if folded.isEmpty || library == nil {
            sections = all
        } else if let library {
            sections = all.compactMap { section in
                let matching = section.snippets.filter { library.searchFields(for: $0).matches(folded) }
                return matching.isEmpty ? nil : Section(id: section.id, title: section.title, snippets: matching)
            }
        }
        let visible = sections.flatMap(\.snippets)
        if selection == nil || !visible.contains(where: { $0.id == selection }) {
            selection = visible.first?.id
        }
    }

    /// Moves through all visible snippets, across groups.
    func moveSelection(by offset: Int) {
        let visible = sections.flatMap(\.snippets)
        guard !visible.isEmpty else { return }
        let current = visible.firstIndex { $0.id == selection } ?? 0
        selection = visible[min(max(current + offset, 0), visible.count - 1)].id
    }
}
