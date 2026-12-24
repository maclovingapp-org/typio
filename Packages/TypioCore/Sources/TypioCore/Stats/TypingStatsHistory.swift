import Foundation

/// One row of typing history: what one Mac saved with one snippet on one day.
public struct TypingStatKey: Hashable, Sendable {
    /// The Mac that made the expansions.
    public var device: UUID
    /// The calendar day where the Mac was at the time, as `yyyymmdd`, or
    /// `estimateDay` for use from before history was kept.
    public var day: Int
    public var snippet: UUID

    public init(device: UUID, day: Int, snippet: UUID) {
        self.device = device
        self.day = day
        self.snippet = snippet
    }

    /// Marks the estimate of use from before history was kept. It has no date,
    /// so it only ever counts towards All Time.
    public static let estimateDay = 0
    /// Estimates describe the whole library, not one Mac's share of it, so
    /// every Mac files them under the same device and they meet in a merge.
    public static let estimateDevice = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    public var isEstimate: Bool { day == Self.estimateDay }

    public static func estimate(snippet: UUID) -> TypingStatKey {
        TypingStatKey(device: estimateDevice, day: estimateDay, snippet: snippet)
    }
}

public struct TypingStatCount: Hashable, Sendable {
    public var characters: Int
    public var expansions: Int

    public static let zero = TypingStatCount(characters: 0, expansions: 0)

    public init(characters: Int, expansions: Int) {
        self.characters = characters
        self.expansions = expansions
    }

    public static func + (lhs: TypingStatCount, rhs: TypingStatCount) -> TypingStatCount {
        TypingStatCount(characters: lhs.characters.addingClamped(rhs.characters), expansions: lhs.expansions.addingClamped(rhs.expansions))
    }
}

/// How much typing Typio has saved: counts per Mac, day and snippet, and
/// nothing about what was typed.
///
/// Built so that Macs can exchange their histories over and over without
/// counting anything twice. Only one Mac ever adds to a given row and its
/// numbers only grow, so merging takes the larger number rather than adding.
/// That makes a merge repeatable and independent of order. Totals are computed
/// by adding up different rows.
///
/// A reset can't simply delete rows, because a Mac that hasn't heard yet would
/// bring them back. So a history belongs to the reset it follows: the newest
/// reset wins, and rows from before it are dropped.
public struct TypingStatsHistory: Equatable, Sendable {
    /// When the history was last reset, by the clock of the Mac that did it.
    public var resetAt: Date?
    public var rows: [TypingStatKey: TypingStatCount]

    public init(resetAt: Date? = nil, rows: [TypingStatKey: TypingStatCount] = [:]) {
        self.resetAt = resetAt
        self.rows = rows
    }

    public var isEmpty: Bool { resetAt == nil && rows.isEmpty }

    /// The history all Macs converge on, from each of theirs.
    public static func merge(_ histories: [TypingStatsHistory]) -> TypingStatsHistory {
        let newestReset = histories.compactMap(\.resetAt).max()
        var merged = TypingStatsHistory(resetAt: newestReset)
        for history in histories where history.resetAt == newestReset {
            for (key, count) in history.rows {
                merged.rows[key] = merged.rows[key].map { reconcile(key, $0, count) } ?? count
            }
        }
        return merged
    }

    /// The same row seen on two Macs, or twice in iCloud.
    ///
    /// Real rows take the larger numbers: they only grow. Estimates take the
    /// smaller: every Mac reads the same synced use counts, so a Mac that
    /// updates later has a larger estimate only because it includes uses that
    /// are already in another Mac's real rows.
    public static func reconcile(_ key: TypingStatKey, _ lhs: TypingStatCount, _ rhs: TypingStatCount) -> TypingStatCount {
        let pick: (Int, Int) -> Int = key.isEstimate ? { Swift.min($0, $1) } : { Swift.max($0, $1) }
        return TypingStatCount(
            characters: pick(lhs.characters, rhs.characters),
            expansions: pick(lhs.expansions, rhs.expansions)
        )
    }
}

// MARK: - Files

extension TypingStatsHistory: Codable {
    private enum CodingKeys: String, CodingKey { case resetAt, macs }

    // Rows nest by Mac and day, so a long history doesn't repeat those on
    // every row. Sorted, so an unchanged history writes identical bytes.
    private struct Mac: Codable {
        let id: UUID
        let days: [Day]
    }

    private struct Day: Codable {
        let day: Int
        let rows: [Row]
    }

    private struct Row: Codable {
        let s: UUID
        let c: Int
        let n: Int
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        resetAt = try container.decodeIfPresent(Date.self, forKey: .resetAt)
        rows = [:]
        for mac in try container.decode([Mac].self, forKey: .macs) {
            for day in mac.days {
                // Days Typio never writes would make the charts run over millions of months.
                guard day.day == TypingStatKey.estimateDay || (2000_01_01...9999_12_31).contains(day.day) else { continue }
                for row in day.rows {
                    rows[TypingStatKey(device: mac.id, day: day.day, snippet: row.s)] = TypingStatCount(characters: row.c, expansions: row.n)
                }
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(resetAt, forKey: .resetAt)
        let macs = Dictionary(grouping: rows, by: \.key.device)
            .sorted { $0.key.uuidString < $1.key.uuidString }
            .map { device, rows in
                Mac(id: device, days: Dictionary(grouping: rows, by: \.key.day)
                    .sorted { $0.key < $1.key }
                    .map { day, rows in
                        Day(day: day, rows: rows
                            .sorted { $0.key.snippet.uuidString < $1.key.snippet.uuidString }
                            .map { Row(s: $0.key.snippet, c: $0.value.characters, n: $0.value.expansions) })
                    })
            }
        try container.encode(macs, forKey: .macs)
    }
}
