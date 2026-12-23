import Foundation
import SwiftData
import TypioCore

extension TypioSchemaV3 {
    /// One row of typing history: what one Mac saved with one snippet on one
    /// day. Numbers and identifiers only, never any text. See `TypingStatsHistory`.
    ///
    /// Each row is only ever changed by the Mac it belongs to, so iCloud's
    /// last-writer-wins can't lose counts. Totals add up rows.
    @Model
    final class TypingStat {
        var deviceID: UUID = UUID()
        var snippetID: UUID = UUID()
        /// `yyyymmdd` where the Mac was at the time; see `TypingStatKey` for
        /// the undated estimate and `resetMarkerDay`.
        var day: Int = 0
        var characters: Int = 0
        var expansions: Int = 0
        /// The reset this row follows. Rows from before the newest one are stale.
        var resetAt: Date?

        init(key: TypingStatKey, count: TypingStatCount, resetAt: Date?) {
            deviceID = key.device
            snippetID = key.snippet
            day = key.day
            characters = count.characters
            expansions = count.expansions
            self.resetAt = resetAt
        }
    }
}

extension TypingStat {
    /// A row that holds no counts, only announces a reset through `resetAt`,
    /// so iCloud carries a reset to other Macs even with no history after it.
    static let resetMarkerDay = -1

    var key: TypingStatKey { TypingStatKey(device: deviceID, day: day, snippet: snippetID) }
    var count: TypingStatCount { TypingStatCount(characters: characters, expansions: expansions) }
    var isResetMarker: Bool { day == Self.resetMarkerDay }
}
