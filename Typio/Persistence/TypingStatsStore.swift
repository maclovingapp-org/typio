import Foundation
import Observation
import OSLog
import SwiftData
import TypioCore

/// Typing history: records expansions, and hands the history to the stats
/// view and to sync as plain values.
///
/// Stored as `TypingStat` rows so iCloud sync carries it. Folder sync reads
/// `history` and gives back the merged result through `apply`.
@MainActor
@Observable
final class TypingStatsStore {
    /// Changes whenever the history or the current day does.
    private(set) var revision = 0

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let device: UUID
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let logger = Logger(subsystem: "app.typio.Typio", category: "Stats")
    @ObservationIgnored private var cachedHistory: TypingStatsHistory?
    @ObservationIgnored private var cachedInsights: (revision: Int, day: Int, insights: TypingStatsInsights)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(context: ModelContext, device: UUID, defaults: UserDefaults = SyncMode.defaults) {
        self.context = context
        self.device = device
        self.defaults = defaults
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.revision += 1 }
            })
        }
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: - Reading

    /// The whole history. Read from the store once, then kept up to date.
    var history: TypingStatsHistory {
        if let cachedHistory { return cachedHistory }
        let history = Self.history(from: fetchRows())
        cachedHistory = history
        return history
    }

    /// The history as of today. Cached until the history or the day changes.
    func insights(now: Date = .now, calendar: Calendar = .current) -> TypingStatsInsights {
        let day = StatsDay.key(for: now, calendar: calendar)
        if let cachedInsights, cachedInsights.revision == revision, cachedInsights.day == day {
            return cachedInsights.insights
        }
        let insights = TypingStatsInsights(history: history, now: now, calendar: calendar)
        cachedInsights = (revision, day, insights)
        return insights
    }

    /// Forgets what's in memory, after iCloud changed the rows underneath.
    func reload() {
        cachedHistory = nil
        revision += 1
    }

    // MARK: - Recording

    /// Adds one expansion to today's row. Doesn't save: the caller saves it
    /// together with the snippet's use count.
    func record(snippetID: UUID, charactersSaved: Int, at date: Date = .now, calendar: Calendar = .current) {
        var history = history
        let key = TypingStatKey(device: device, day: StatsDay.key(for: date, calendar: calendar), snippet: snippetID)
        let count = (history.rows[key] ?? .zero) + TypingStatCount(characters: charactersSaved, expansions: 1)
        history.rows[key] = count

        let (deviceID, day) = (key.device, key.day)
        var descriptor = FetchDescriptor<TypingStat>(predicate: #Predicate {
            $0.day == day && $0.snippetID == snippetID && $0.deviceID == deviceID
        })
        descriptor.fetchLimit = 1
        if let row = try? context.fetch(descriptor).first {
            row.characters = count.characters
            row.expansions = count.expansions
        } else {
            context.insert(TypingStat(key: key, count: count, resetAt: history.resetAt))
        }
        cachedHistory = history
        revision += 1
    }

    // MARK: - Past use

    /// Once per Mac, starts All Time from the use counts Typio already had.
    /// They say how often but not when, so this is an undated estimate. Skipped
    /// after a reset, which also cleared what this would bring back.
    func seedFromPastUse() {
        guard !defaults.bool(forKey: SettingsKey.typingStatsSeeded) else { return }
        defaults.set(true, forKey: SettingsKey.typingStatsSeeded)
        guard history.resetAt == nil else { return }

        let snippets = (try? context.fetch(FetchDescriptor<Snippet>(predicate: #Predicate { $0.usageCount > 0 }))) ?? []
        var seeded = TypingStatsHistory()
        for snippet in snippets {
            seeded.rows[.estimate(snippet: snippet.id)] = TypingSavings.estimate(
                uses: snippet.usageCount, content: snippet.content, shortcut: snippet.shortcut
            )
        }
        guard !seeded.rows.isEmpty else { return }
        apply(seeded)
        context.saveChanges()
        logger.info("Estimated past use of \(seeded.rows.count) snippets")
    }

    // MARK: - Sync and reset

    /// Merges a history from elsewhere into the rows, changing only those that
    /// differ. Merges rather than replaces because expansions may have happened
    /// here since it was read. Doesn't save: sync saves everything together.
    func apply(_ incoming: TypingStatsHistory) {
        let target = TypingStatsHistory.merge([history, incoming])
        guard target != history else { return }
        let rows = fetchRows()
        Self.write(target, over: rows, in: context)
        cachedHistory = target
        revision += 1
    }

    /// Clears the history here and, through sync, on every other Mac.
    func reset(at date: Date = .now) {
        apply(TypingStatsHistory(resetAt: date))
        context.saveChanges()
    }

    private func fetchRows() -> [TypingStat] {
        do {
            return try context.fetch(FetchDescriptor<TypingStat>())
        } catch {
            logger.error("Couldn't read typing history: \(error)")
            return []
        }
    }

    // MARK: - Rows

    /// What rows add up to: the newest reset wins, and copies of a row merge.
    private static func history(from rows: [TypingStat]) -> TypingStatsHistory {
        let newestReset = rows.compactMap(\.resetAt).max()
        var history = TypingStatsHistory(resetAt: newestReset)
        for row in rows where !row.isResetMarker && row.resetAt == newestReset {
            let key = row.key
            let count = row.count
            history.rows[key] = history.rows[key].map { TypingStatsHistory.reconcile(key, $0, count) } ?? count
        }
        return history
    }

    /// Makes the rows say exactly `target`, deleting whatever doesn't belong.
    /// Returns how many rows it removed.
    @discardableResult
    private static func write(_ target: TypingStatsHistory, over rows: [TypingStat], in context: ModelContext) -> Int {
        var removed = 0
        var seen: Set<TypingStatKey> = []
        var hasMarker = false
        for row in rows {
            if row.isResetMarker, row.resetAt == target.resetAt, !hasMarker {
                hasMarker = true
                continue
            }
            let key = row.key
            guard !row.isResetMarker, let count = target.rows[key], seen.insert(key).inserted else {
                context.delete(row)
                removed += 1
                continue
            }
            if row.count != count {
                row.characters = count.characters
                row.expansions = count.expansions
            }
            if row.resetAt != target.resetAt { row.resetAt = target.resetAt }
        }
        for (key, count) in target.rows where !seen.contains(key) {
            context.insert(TypingStat(key: key, count: count, resetAt: target.resetAt))
        }
        if let resetAt = target.resetAt, !hasMarker {
            let marker = TypingStatKey(device: TypingStatKey.estimateDevice, day: TypingStat.resetMarkerDay, snippet: TypingStatKey.estimateDevice)
            context.insert(TypingStat(key: marker, count: .zero, resetAt: resetAt))
        }
        return removed
    }

    /// Merges copies of a row that iCloud delivered and removes rows from
    /// before the newest reset. Returns how many rows it removed. Doesn't save.
    static func tidy(in context: ModelContext) -> Int {
        guard let rows = try? context.fetch(FetchDescriptor<TypingStat>()), !rows.isEmpty else { return 0 }
        return write(history(from: rows), over: rows, in: context)
    }
}
