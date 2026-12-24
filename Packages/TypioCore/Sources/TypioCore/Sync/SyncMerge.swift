import Foundation

extension Int {
    /// Adds counts read from a file, which may hold absurd numbers. The result is
    /// capped well below `Int.max`, so counting on from it can't overflow either.
    func addingClamped(_ other: Int) -> Int {
        let limit = 1_000_000_000_000_000
        return Swift.min(Swift.max(self, 0), limit) + Swift.min(Swift.max(other, 0), limit)
    }
}

/// How libraries from several Macs become one.
///
/// Every item carries `modifiedAt`, the moment its current version was made.
/// The newest version of each item wins; a deletion wins over versions older
/// than it. Merging is order-independent and repeatable, so every Mac that
/// reads the same files arrives at the same library.
public enum SyncMerge {
    /// Deletions are remembered this long, so a Mac that was away can still
    /// learn about them. After that they're forgotten to keep files small.
    public static let tombstoneLifetime: TimeInterval = 180 * 24 * 60 * 60

    // MARK: - Stamping local changes

    /// Gives a fresh reading of this Mac's library its sync timestamps.
    ///
    /// Anything unchanged since `baseline` (what this Mac last wrote) keeps
    /// its timestamp. Anything new or different takes its own edit time (the
    /// `modifiedAt` it arrives with) when that's newer than the baseline's,
    /// and `now` otherwise. Anything in the baseline that's gone was deleted
    /// here, now. Comparing content
    /// rather than trusting edit dates catches every kind of change, including
    /// ones (moving to the Trash, reordering groups) that don't touch them.
    ///
    /// Without a baseline (the first sync with a folder), items keep the
    /// times they arrived with, usually their last edit, so the newer side
    /// of each snippet wins when two libraries first meet.
    public static func stamp(_ local: SyncContent, against baseline: SyncContent?, now: Date) -> SyncContent {
        guard let baseline else { return local }
        var stamped = local
        stamped.snippets = stamp(local.snippets, baseline.snippets, now: now)
        stamped.groups = stamp(local.groups, baseline.groups, now: now)
        stamped.exclusions = stamp(local.exclusions, baseline.exclusions, now: now)
        stamped.settings = stamp(local.settings, baseline.settings, now: now)

        stamped.deleted = baseline.deleted
        for id in baseline.snippets.keys where local.snippets[id] == nil {
            stamped.deleted.snippets[id] = now
        }
        for id in baseline.groups.keys where local.groups[id] == nil {
            stamped.deleted.groups[id] = now
        }
        for id in baseline.exclusions.keys where local.exclusions[id] == nil {
            stamped.deleted.exclusions[id] = now
        }
        return stamped
    }

    private static func stamp<Key, Item: SyncItem>(_ local: [Key: Item], _ baseline: [Key: Item], now: Date) -> [Key: Item] {
        var stamped = local
        for (key, item) in local {
            let previous = baseline[key]
            if let previous, previous.hasSameContent(as: item) {
                stamped[key]?.modifiedAt = previous.modifiedAt
            } else if item.modifiedAt > (previous?.modifiedAt ?? .distantPast), item.modifiedAt <= now {
                // The item's own edit time, when it has one newer than what this
                // Mac last wrote: an edit made offline then competes by when it
                // was made, not when it synced.
                continue
            } else {
                // A change that left no edit time (moving to the Trash, say).
                stamped[key]?.modifiedAt = now
            }
        }
        return stamped
    }

    // MARK: - Merging

    /// The library that every Mac converges on, from all of their contents.
    public static func merge(_ contents: [SyncContent]) -> SyncContent {
        var merged = SyncContent()
        for content in contents {
            merged.snippets.merge(content.snippets, uniquingKeysWith: newer)
            merged.groups.merge(content.groups, uniquingKeysWith: newer)
            merged.exclusions.merge(content.exclusions, uniquingKeysWith: newer)
            merged.settings.merge(content.settings, uniquingKeysWith: newer)
            merged.deleted.snippets.merge(content.deleted.snippets, uniquingKeysWith: max)
            merged.deleted.groups.merge(content.deleted.groups, uniquingKeysWith: max)
            merged.deleted.exclusions.merge(content.deleted.exclusions, uniquingKeysWith: max)
        }
        // An item survives only if it changed after it was deleted (recreated).
        merged.snippets = merged.snippets.filter { isAlive($0.value.modifiedAt, deletedAt: merged.deleted.snippets[$0.key]) }
        merged.groups = merged.groups.filter { isAlive($0.value.modifiedAt, deletedAt: merged.deleted.groups[$0.key]) }
        merged.exclusions = merged.exclusions.filter { isAlive($0.value.modifiedAt, deletedAt: merged.deleted.exclusions[$0.key]) }
        // Snippets in a deleted group become ungrouped, as they do locally.
        for (id, snippet) in merged.snippets {
            if let groupID = snippet.groupID, merged.groups[groupID] == nil {
                merged.snippets[id]?.groupID = nil
            }
        }
        return merged
    }

    /// The newer of two versions. Equal times are broken by content, so
    /// every Mac picks the same one.
    public static func newer<Item: SyncItem>(_ lhs: Item, _ rhs: Item) -> Item {
        if lhs.modifiedAt != rhs.modifiedAt { return lhs.modifiedAt > rhs.modifiedAt ? lhs : rhs }
        return String(describing: lhs) >= String(describing: rhs) ? lhs : rhs
    }

    private static func isAlive(_ modifiedAt: Date, deletedAt: Date?) -> Bool {
        guard let deletedAt else { return true }
        return modifiedAt > deletedAt
    }

    /// Forgets deletions older than `tombstoneLifetime`.
    public static func pruned(_ content: SyncContent, now: Date) -> SyncContent {
        let cutoff = now.addingTimeInterval(-tombstoneLifetime)
        var pruned = content
        pruned.deleted.snippets = content.deleted.snippets.filter { $0.value > cutoff }
        pruned.deleted.groups = content.deleted.groups.filter { $0.value > cutoff }
        pruned.deleted.exclusions = content.deleted.exclusions.filter { $0.value > cutoff }
        return pruned
    }

    // MARK: - First meeting

    /// Snippets on this Mac that already exist in the folder under another
    /// identity: the same name, shortcut and text, made separately on each
    /// Mac (the onboarding example, say). They're dropped from this Mac on
    /// first connection, so merging doesn't leave pairs of duplicates.
    public static func duplicatesOnFirstConnection(local: SyncContent, folder: SyncContent) -> Set<UUID> {
        // Counted by what they expand to, so two large libraries meet in one pass each.
        var unclaimed: [[String]: Int] = [:]
        for snippet in folder.snippets.values where local.snippets[snippet.id] == nil {
            unclaimed[[snippet.name, snippet.shortcut, snippet.content], default: 0] += 1
        }
        var duplicates: Set<UUID> = []
        for snippet in local.snippets.values.sorted(by: { $0.id.uuidString < $1.id.uuidString })
        where folder.snippets[snippet.id] == nil {
            let likeness = [snippet.name, snippet.shortcut, snippet.content]
            guard let remaining = unclaimed[likeness], remaining > 0 else { continue }
            duplicates.insert(snippet.id)
            unclaimed[likeness] = remaining - 1
        }
        return duplicates
    }

    // MARK: - Usage

    /// Each snippet's use count summed over every Mac, and its latest use.
    public static func totalUsage(_ documents: [[UUID: SyncUsage]]) -> [UUID: SyncUsage] {
        var total: [UUID: SyncUsage] = [:]
        for usage in documents {
            for (id, use) in usage {
                let current = total[id] ?? SyncUsage(count: 0, lastUsedAt: nil)
                total[id] = SyncUsage(
                    count: current.count.addingClamped(use.count),
                    lastUsedAt: [current.lastUsedAt, use.lastUsedAt].compactMap { $0 }.max()
                )
            }
        }
        return total
    }
}
