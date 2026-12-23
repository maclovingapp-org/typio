import Foundation
import SwiftUI
import TypioCore

/// Sort orders offered in the snippet list.
enum SnippetSort: String, CaseIterable, Identifiable {
    case name
    case shortcut
    case dateModified
    case dateCreated

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .name: "Name"
        case .shortcut: "Shortcut"
        case .dateModified: "Date Modified"
        case .dateCreated: "Date Created"
        }
    }

    /// Dates read most naturally newest-first; text reads A to Z.
    var defaultAscending: Bool {
        switch self {
        case .name, .shortcut: true
        case .dateModified, .dateCreated: false
        }
    }

    /// Sorts records by precomputed byte keys; nothing is read from SwiftData
    /// or normalized while comparing. Indices are sorted rather than the
    /// records themselves, which are large enough that moving them around
    /// would dominate.
    func sorted(_ records: [SnippetRecord], ascending: Bool) -> [SnippetRecord] {
        let order: [Int]
        switch self {
        case .name:
            order = Self.order(records, keys: records.map(\.nameKey), ascending: ascending)
        case .shortcut:
            order = Self.order(records, keys: records.map { Array(NaturalSortKey.make($0.shortcut).utf8) }, ascending: ascending)
        case .dateModified:
            let dates = records.map(\.updatedAt)
            order = records.indices.sorted { ascending ? dates[$0] < dates[$1] : dates[$0] > dates[$1] }
        case .dateCreated:
            let dates = records.map(\.createdAt)
            order = records.indices.sorted { ascending ? dates[$0] < dates[$1] : dates[$0] > dates[$1] }
        }
        return order.map { records[$0] }
    }

    /// Ties (same name) list the newest first, whichever way the order runs.
    private static func order(_ records: [SnippetRecord], keys: [[UInt8]], ascending: Bool) -> [Int] {
        let created = records.map(\.createdAt)
        return records.indices.sorted { lhs, rhs in
            let comparison = compare(keys[lhs], keys[rhs])
            if comparison == 0 { return created[lhs] > created[rhs] }
            return ascending ? comparison < 0 : comparison > 0
        }
    }

    private static func compare(_ lhs: [UInt8], _ rhs: [UInt8]) -> Int32 {
        lhs.withUnsafeBufferPointer { left in
            rhs.withUnsafeBufferPointer { right in
                let shared = min(left.count, right.count)
                if shared > 0, let a = left.baseAddress, let b = right.baseAddress {
                    let result = memcmp(a, b, shared)
                    if result != 0 { return result }
                }
                return left.count == right.count ? 0 : (left.count < right.count ? -1 : 1)
            }
        }
    }
}
