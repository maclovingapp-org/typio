import Foundation

/// One Mac's file in a sync folder: everything it knows about the library,
/// plus its own usage counts.
///
/// Each Mac writes only its own document and reads everyone else's, so a
/// cloud service (Dropbox, Google Drive, iCloud Drive) never sees two Macs
/// writing the same file, which is what produces "conflicted copies".
public struct SyncDocument: Codable, Equatable, Sendable {
    public static let format = "app.typio.sync"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    public var device: SyncDevice
    public var writtenAt: Date
    public var content: SyncContent
    /// This Mac's own uses of each snippet. Totals are the sum over all Macs.
    public var usage: [UUID: SyncUsage]
    /// Typing history, from every Mac this one has heard from. Merging it is
    /// repeatable, so holding other Macs' rows can't count them twice, and
    /// history outlives a Mac that stops syncing. Macs on older versions of
    /// Typio ignore this.
    public var stats: TypingStatsHistory

    public init(
        device: SyncDevice,
        writtenAt: Date = .now,
        content: SyncContent,
        usage: [UUID: SyncUsage],
        stats: TypingStatsHistory = TypingStatsHistory()
    ) {
        format = Self.format
        version = Self.currentVersion
        self.device = device
        self.writtenAt = writtenAt
        self.content = content
        self.usage = usage
        self.stats = stats
    }

    private enum CodingKeys: String, CodingKey {
        case format, version, device, writtenAt, content, usage, stats
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(String.self, forKey: .format)
        version = try container.decode(Int.self, forKey: .version)
        guard format == Self.format else { throw SyncError.notASyncFile }
        guard version <= Self.currentVersion else { throw SyncError.newerVersion(version) }
        device = try container.decode(SyncDevice.self, forKey: .device)
        writtenAt = try container.decode(Date.self, forKey: .writtenAt)
        content = try container.decode(SyncContent.self, forKey: .content)
        // Encoded as a list: JSON objects can only have string keys.
        let uses = try container.decode([UsageEntry].self, forKey: .usage)
        usage = Dictionary(uses.map { ($0.id, SyncUsage(count: $0.count, lastUsedAt: $0.lastUsedAt)) }, uniquingKeysWith: { first, _ in first })
        // Absent in files from Macs on older versions of Typio.
        stats = try container.decodeIfPresent(TypingStatsHistory.self, forKey: .stats) ?? TypingStatsHistory()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(format, forKey: .format)
        try container.encode(version, forKey: .version)
        try container.encode(device, forKey: .device)
        try container.encode(writtenAt, forKey: .writtenAt)
        try container.encode(content, forKey: .content)
        let uses = usage.map { UsageEntry(id: $0.key, count: $0.value.count, lastUsedAt: $0.value.lastUsedAt) }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        try container.encode(uses, forKey: .usage)
        if !stats.isEmpty { try container.encode(stats, forKey: .stats) }
    }

    private struct UsageEntry: Codable {
        let id: UUID
        let count: Int
        let lastUsedAt: Date?
    }

    // MARK: - Files

    /// Compact JSON with stable ordering, so an unchanged library writes
    /// identical bytes. Dates are stored as exact numbers (seconds since 2001)
    /// rather than text, which keeps only milliseconds: a date must read back
    /// exactly equal, or every sync would see every item as changed.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> SyncDocument {
        do {
            return try JSONDecoder().decode(SyncDocument.self, from: data)
        } catch let error as SyncError {
            throw error
        } catch {
            throw SyncError.damaged
        }
    }
}

public struct SyncDevice: Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

public struct SyncUsage: Codable, Hashable, Sendable {
    public var count: Int
    public var lastUsedAt: Date?

    public init(count: Int, lastUsedAt: Date?) {
        self.count = count
        self.lastUsedAt = lastUsedAt
    }
}

/// The shared part of the library: what every Mac converges on.
public struct SyncContent: Codable, Equatable, Sendable {
    public var snippets: [UUID: SyncSnippet]
    public var groups: [UUID: SyncGroup]
    public var exclusions: [String: SyncExclusion]
    public var settings: [String: SyncSetting]
    public var deleted: Tombstones

    public init(
        snippets: [UUID: SyncSnippet] = [:],
        groups: [UUID: SyncGroup] = [:],
        exclusions: [String: SyncExclusion] = [:],
        settings: [String: SyncSetting] = [:],
        deleted: Tombstones = Tombstones()
    ) {
        self.snippets = snippets
        self.groups = groups
        self.exclusions = exclusions
        self.settings = settings
        self.deleted = deleted
    }

    /// When things were deleted, so a deletion can beat an older edit
    /// elsewhere and isn't undone by a Mac that hasn't heard of it yet.
    public struct Tombstones: Codable, Equatable, Sendable {
        public var snippets: [UUID: Date]
        public var groups: [UUID: Date]
        public var exclusions: [String: Date]

        public init(snippets: [UUID: Date] = [:], groups: [UUID: Date] = [:], exclusions: [String: Date] = [:]) {
            self.snippets = snippets
            self.groups = groups
            self.exclusions = exclusions
        }

        private enum CodingKeys: String, CodingKey { case snippets, groups, exclusions }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            snippets = try Self.uuidMap(container.decode([String: Date].self, forKey: .snippets))
            groups = try Self.uuidMap(container.decode([String: Date].self, forKey: .groups))
            exclusions = try container.decode([String: Date].self, forKey: .exclusions)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(Dictionary(uniqueKeysWithValues: snippets.map { ($0.key.uuidString, $0.value) }), forKey: .snippets)
            try container.encode(Dictionary(uniqueKeysWithValues: groups.map { ($0.key.uuidString, $0.value) }), forKey: .groups)
            try container.encode(exclusions, forKey: .exclusions)
        }

        private static func uuidMap(_ map: [String: Date]) -> [UUID: Date] {
            Dictionary(map.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } }, uniquingKeysWith: max)
        }
    }

    private enum CodingKeys: String, CodingKey { case snippets, groups, exclusions, settings, deleted }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let snippetList = try container.decode([SyncSnippet].self, forKey: .snippets)
        snippets = Dictionary(snippetList.map { ($0.id, $0) }, uniquingKeysWith: SyncMerge.newer)
        let groupList = try container.decode([SyncGroup].self, forKey: .groups)
        groups = Dictionary(groupList.map { ($0.id, $0) }, uniquingKeysWith: SyncMerge.newer)
        let exclusionList = try container.decode([SyncExclusion].self, forKey: .exclusions)
        exclusions = Dictionary(exclusionList.map { ($0.bundleIdentifier, $0) }, uniquingKeysWith: SyncMerge.newer)
        settings = try container.decode([String: SyncSetting].self, forKey: .settings)
        deleted = try container.decode(Tombstones.self, forKey: .deleted)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(snippets.values.sorted { $0.id.uuidString < $1.id.uuidString }, forKey: .snippets)
        try container.encode(groups.values.sorted { $0.id.uuidString < $1.id.uuidString }, forKey: .groups)
        try container.encode(exclusions.values.sorted { $0.bundleIdentifier < $1.bundleIdentifier }, forKey: .exclusions)
        try container.encode(settings, forKey: .settings)
        try container.encode(deleted, forKey: .deleted)
    }
}

/// Anything that syncs: it has a sync timestamp, and two versions can be
/// compared ignoring it.
public protocol SyncItem: Hashable, Sendable {
    /// When this version came into being, by the clock of the Mac that made it.
    var modifiedAt: Date { get set }
}

extension SyncItem {
    /// Equal apart from the sync timestamp.
    public func hasSameContent(as other: Self) -> Bool {
        var copy = other
        copy.modifiedAt = modifiedAt
        return copy == self
    }
}

public struct SyncSnippet: SyncItem, Codable {
    public var id: UUID
    public var name: String
    public var shortcut: String
    public var content: String
    public var notes: String
    /// Raw `ExpansionTrigger`, or `nil` to follow each Mac's default.
    public var trigger: String?
    public var isEnabled: Bool
    public var isFavorite: Bool
    public var trashedAt: Date?
    public var groupID: UUID?
    public var kind: String
    public var createdAt: Date
    /// The app's "Date Modified", kept as is so it means the same everywhere.
    public var updatedAt: Date
    public var modifiedAt: Date

    public init(
        id: UUID, name: String, shortcut: String, content: String, notes: String, trigger: String?,
        isEnabled: Bool, isFavorite: Bool, trashedAt: Date?, groupID: UUID?, kind: String,
        createdAt: Date, updatedAt: Date, modifiedAt: Date
    ) {
        self.id = id
        self.name = name
        self.shortcut = shortcut
        self.content = content
        self.notes = notes
        self.trigger = trigger
        self.isEnabled = isEnabled
        self.isFavorite = isFavorite
        self.trashedAt = trashedAt
        self.groupID = groupID
        self.kind = kind
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.modifiedAt = modifiedAt
    }

    /// The same snippet in the sense that matters when two libraries first
    /// meet: it would expand to the same thing.
    public func looksLike(_ other: SyncSnippet) -> Bool {
        name == other.name && shortcut == other.shortcut && content == other.content
    }
}

public struct SyncGroup: SyncItem, Codable {
    public var id: UUID
    public var name: String
    public var sortOrder: Int
    public var createdAt: Date
    public var modifiedAt: Date

    public init(id: UUID, name: String, sortOrder: Int, createdAt: Date, modifiedAt: Date) {
        self.id = id
        self.name = name
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

public struct SyncExclusion: SyncItem, Codable {
    public var bundleIdentifier: String
    public var displayName: String
    public var createdAt: Date
    public var modifiedAt: Date

    public init(bundleIdentifier: String, displayName: String, createdAt: Date, modifiedAt: Date) {
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

/// A preference value that syncs (trigger, prefix, sound, global shortcuts).
public struct SyncSetting: SyncItem, Codable {
    public var value: SyncValue
    public var modifiedAt: Date

    public init(value: SyncValue, modifiedAt: Date) {
        self.value = value
        self.modifiedAt = modifiedAt
    }
}

/// The property-list values Typio's synced settings use.
public enum SyncValue: Codable, Hashable, Sendable {
    case string(String)
    case bool(Bool)
    case int(Int)
    case data(Data)
    /// Not set: the Mac's default applies.
    case none
}

public enum SyncError: LocalizedError, Equatable, Sendable {
    case notASyncFile
    case newerVersion(Int)
    case damaged
    case needsPassphrase
    case wrongPassphrase

    public var errorDescription: String? {
        switch self {
        case .notASyncFile: "This isn't a Typio sync file."
        case .newerVersion: "This sync folder was written by a newer version of Typio. Update Typio on this Mac."
        case .damaged: "A sync file is damaged and was skipped."
        case .needsPassphrase: "This sync folder is encrypted. Enter its passphrase on this Mac."
        case .wrongPassphrase: "That passphrase doesn't open this sync folder."
        }
    }
}
