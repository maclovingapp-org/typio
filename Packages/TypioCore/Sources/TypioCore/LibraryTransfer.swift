import Foundation

/// A snippet library in a neutral form, independent of how it is stored.
/// Importers produce it; the app decides how to merge it.
public struct PortableLibrary: Codable, Hashable, Sendable {
    public struct Group: Codable, Hashable, Sendable {
        public var id: UUID
        public var name: String
        public var sortOrder: Int

        public init(id: UUID, name: String, sortOrder: Int) {
            self.id = id
            self.name = name
            self.sortOrder = sortOrder
        }
    }

    public struct Snippet: Codable, Hashable, Sendable {
        public var id: UUID
        public var name: String
        public var shortcut: String
        public var content: String
        public var notes: String
        public var groupID: UUID?
        /// Raw `ExpansionTrigger`, or `nil` for the importing user's default.
        public var trigger: String?
        public var isEnabled: Bool
        public var isFavorite: Bool
        public var kind: String
        public var createdAt: Date
        public var updatedAt: Date

        public init(
            id: UUID, name: String, shortcut: String, content: String, notes: String = "",
            groupID: UUID? = nil, trigger: String? = nil, isEnabled: Bool = true, isFavorite: Bool = false,
            kind: String = "plainText", createdAt: Date = .now, updatedAt: Date = .now
        ) {
            self.id = id
            self.name = name
            self.shortcut = shortcut
            self.content = content
            self.notes = notes
            self.groupID = groupID
            self.trigger = trigger
            self.isEnabled = isEnabled
            self.isFavorite = isFavorite
            self.kind = kind
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

    public var groups: [Group]
    public var snippets: [Snippet]

    public init(groups: [Group], snippets: [Snippet]) {
        self.groups = groups
        self.snippets = snippets
    }
}

/// A file format Typio can import. New formats (other text expanders'
/// exports) conform to this and join `LibraryImport.formats`.
public protocol SnippetImportFormat {
    static var name: String { get }
    static func canRead(_ data: Data) -> Bool
    static func read(_ data: Data) throws -> PortableLibrary
}

public enum LibraryImportError: LocalizedError, Equatable {
    case unrecognizedFormat
    case newerVersion(Int)
    case damaged

    public var errorDescription: String? {
        switch self {
        case .unrecognizedFormat:
            String(localized: "This file isn’t a Typio export.")
        case .newerVersion:
            String(localized: "This file was exported by a newer version of Typio. Update Typio to import it.")
        case .damaged:
            String(localized: "This file looks damaged and couldn’t be read.")
        }
    }
}

/// Typio's own export format: versioned JSON, readable and diffable.
///
/// ```json
/// { "format": "app.typio.export", "version": 1, "exportedAt": "…", "groups": […], "snippets": […] }
/// ```
///
/// Versions only ever add fields. Readers ignore fields they don't know,
/// and refuse files from a newer major version rather than lose data.
public enum TypioExportFormat: SnippetImportFormat {
    public static let name = "Typio"
    public static let identifier = "app.typio.export"
    public static let currentVersion = 1

    /// Dates keep their fractional seconds, so edit times survive a round trip exactly.
    private static let fractionalDates = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let plainDates = Date.ISO8601FormatStyle()

    private struct Envelope: Codable {
        var format: String
        var version: Int
        var exportedAt: Date
        var groups: [PortableLibrary.Group]
        var snippets: [PortableLibrary.Snippet]
    }

    private struct Header: Decodable {
        var format: String?
        var version: Int?
    }

    public static func write(_ library: PortableLibrary, exportedAt: Date = .now) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(fractionalDates))
        }
        let envelope = Envelope(
            format: identifier,
            version: currentVersion,
            exportedAt: exportedAt,
            groups: library.groups,
            snippets: library.snippets
        )
        return try encoder.encode(envelope)
    }

    public static func canRead(_ data: Data) -> Bool {
        (try? JSONDecoder().decode(Header.self, from: data))?.format == identifier
    }

    public static func read(_ data: Data) throws -> PortableLibrary {
        guard let header = try? JSONDecoder().decode(Header.self, from: data), header.format == identifier else {
            throw LibraryImportError.unrecognizedFormat
        }
        if let version = header.version, version > currentVersion {
            throw LibraryImportError.newerVersion(version)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = try? fractionalDates.parse(text) { return date }
            if let date = try? plainDates.parse(text) { return date }
            throw LibraryImportError.damaged
        }
        do {
            let envelope = try decoder.decode(Envelope.self, from: data)
            return PortableLibrary(groups: envelope.groups, snippets: envelope.snippets)
        } catch {
            throw LibraryImportError.damaged
        }
    }
}

/// Picks the right format for a file.
public enum LibraryImport {
    public static var formats: [any SnippetImportFormat.Type] { [TypioExportFormat.self] }

    public static func read(_ data: Data) throws -> PortableLibrary {
        guard let format = formats.first(where: { $0.canRead(data) }) else {
            throw LibraryImportError.unrecognizedFormat
        }
        return try format.read(data)
    }
}
