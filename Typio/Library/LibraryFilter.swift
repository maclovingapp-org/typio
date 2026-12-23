import Foundation
import TypioCore

/// Decides which snippets the list shows for a sidebar destination and search.
enum LibraryFilter {
    static func belongs(_ record: SnippetRecord, to item: SidebarItem?) -> Bool {
        switch item {
        case .all, nil: !record.isInTrash
        case .favorites: !record.isInTrash && record.isFavorite
        case .group(let id): !record.isInTrash && record.groupID == id
        case .trash: record.isInTrash
        case .stats: false
        }
    }

    /// The records of an already sorted section that match the search, in the
    /// same order. Pinned snippets (the selection) always stay visible.
    static func matching(_ section: [SnippetRecord], query: SearchQuery, pinned: Set<UUID>, library: LibraryIndex) -> [SnippetRecord] {
        let folded = FoldedQuery(query)
        guard !folded.isEmpty else { return section }
        return section.filter { pinned.contains($0.id) || library.searchFields(for: $0).matches(folded) }
    }
}

/// How many snippets each sidebar destination holds, counted in one pass.
struct SidebarCounts {
    var all = 0
    var favorites = 0
    var trash = 0
    var byGroup: [UUID: Int] = [:]

    init(_ records: [SnippetRecord]) {
        for record in records {
            if record.isInTrash {
                trash += 1
                continue
            }
            all += 1
            if record.isFavorite { favorites += 1 }
            if let groupID = record.groupID { byGroup[groupID, default: 0] += 1 }
        }
    }
}
