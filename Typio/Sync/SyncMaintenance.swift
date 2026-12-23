import Foundation
import OSLog
import SwiftData

/// Keeps a synced library tidy.
///
/// iCloud can't enforce unique IDs, so the same snippet or group can arrive
/// twice, for example after importing one backup on two Macs, and two Macs
/// can exclude the same app. This merges such duplicates, keeping the most
/// recently edited copy. It's cheap enough to run at launch and after every
/// batch of changes from iCloud.
@MainActor
enum SyncMaintenance {
    private static let logger = Logger(subsystem: "app.typio.Typio", category: "Sync")

    /// Merges duplicates and saves. Returns how many objects were removed.
    @discardableResult
    static func mergeDuplicates(in context: ModelContext) -> Int {
        var removed = 0

        let groups = (try? context.fetch(FetchDescriptor<SnippetGroup>())) ?? []
        for duplicates in Dictionary(grouping: groups, by: \.id).values where duplicates.count > 1 {
            let keeper = newest(duplicates, by: \.updatedAt)
            for group in duplicates where group !== keeper {
                for snippet in group.snippets ?? [] { snippet.group = keeper }
                context.delete(group)
                removed += 1
            }
        }

        let snippets = (try? context.fetch(FetchDescriptor<Snippet>())) ?? []
        for duplicates in Dictionary(grouping: snippets, by: \.id).values where duplicates.count > 1 {
            let keeper = newest(duplicates, by: \.updatedAt)
            // Copies share their history; keep the fullest record of it.
            keeper.usageCount = duplicates.map(\.usageCount).max() ?? keeper.usageCount
            keeper.lastUsedAt = duplicates.compactMap(\.lastUsedAt).max()
            for snippet in duplicates where snippet !== keeper {
                context.delete(snippet)
                removed += 1
            }
        }

        let exclusions = (try? context.fetch(FetchDescriptor<AppExclusion>())) ?? []
        for duplicates in Dictionary(grouping: exclusions, by: \.bundleIdentifier).values where duplicates.count > 1 {
            let keeper = duplicates.min { $0.createdAt < $1.createdAt }
            for exclusion in duplicates where exclusion !== keeper {
                context.delete(exclusion)
                removed += 1
            }
        }

        removed += TypingStatsStore.tidy(in: context)

        if removed > 0 {
            do {
                try context.save()
                logger.info("Merged \(removed) duplicate objects")
            } catch {
                logger.error("Couldn't save merged duplicates: \(error)")
            }
        }
        return removed
    }

    private static func newest<T>(_ items: [T], by date: KeyPath<T, Date>) -> T {
        items.max { $0[keyPath: date] < $1[keyPath: date] }!
    }
}
