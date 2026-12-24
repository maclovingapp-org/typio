import CoreData
import Foundation
import Observation
import OSLog
import SwiftData
import TypioCore

/// One snippet as plain values, read from SwiftData once per change.
///
/// Everything the library window and Quick Search show or sort by is here,
/// including derived values (sort keys, preview), so drawing, sorting,
/// counting and searching never touch SwiftData. Its property access is slow
/// enough to dominate when repeated across thousands of snippets.
struct SnippetRecord: Equatable {
    let persistentID: PersistentIdentifier
    let id: UUID
    let name: String
    let shortcut: String
    let content: String
    let notes: String
    let triggerOverride: ExpansionTrigger?
    let isEnabled: Bool
    let isFavorite: Bool
    let trashedAt: Date?
    var isInTrash: Bool { trashedAt != nil }
    let groupID: UUID?
    let kind: String
    let createdAt: Date
    let updatedAt: Date
    var usageCount: Int
    var lastUsedAt: Date?
    let displayName: String
    /// The natural sort key as UTF-8 bytes, which compare far faster than
    /// strings and in the same order (the key is folded and normalized).
    let nameKey: [UInt8]

    /// Computed when drawn rather than stored: only visible rows need it.
    var preview: String { SnippetPreview.make(from: content) }

    init(_ snippet: Snippet) {
        persistentID = snippet.persistentModelID
        id = snippet.id
        name = snippet.name
        shortcut = snippet.shortcut
        content = snippet.content
        notes = snippet.notes
        triggerOverride = snippet.triggerOverride
        isEnabled = snippet.isEnabled
        isFavorite = snippet.isFavorite
        trashedAt = snippet.trashedAt
        groupID = snippet.group?.id
        kind = snippet.kindRaw
        createdAt = snippet.createdAt
        updatedAt = snippet.updatedAt
        usageCount = snippet.usageCount
        lastUsedAt = snippet.lastUsedAt
        displayName = name.isEmpty ? String(localized: "Untitled Snippet") : name
        nameKey = Array(NaturalSortKey.make(displayName).utf8)
    }

    func shortcutCandidate(defaultTrigger: ExpansionTrigger) -> ShortcutCandidate {
        ShortcutCandidate(
            id: id,
            name: displayName,
            shortcut: shortcut,
            trigger: triggerOverride ?? defaultTrigger,
            isEnabled: isEnabled
        )
    }

    /// Equal apart from usage, which only Quick Search's suggestions and sync
    /// care about. Using a snippet then doesn't redraw the window.
    func isListEquivalent(to other: SnippetRecord) -> Bool {
        var copy = self
        copy.lastUsedAt = other.lastUsedAt
        copy.usageCount = other.usageCount
        return copy == other
    }
}

/// The library as plain records, kept up to date from what each save reports.
///
/// The library window and Quick Search derive everything from this instead
/// of SwiftData queries: a query refetches every snippet after every save
/// (45 ms with 5,000 snippets), while this reads only the snippets a save
/// touched. Loaded on first use; reloaded only after synced changes, group
/// deletions and very large saves.
@MainActor
@Observable
final class LibraryIndex {
    /// Bumped when anything the window shows changes.
    private(set) var listRevision = 0
    /// Bumped on every change, including when a snippet was last used.
    private(set) var revision = 0

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let containerID: ObjectIdentifier
    @ObservationIgnored private var recordsByID: [PersistentIdentifier: SnippetRecord] = [:]
    @ObservationIgnored private var orderedRecords: [SnippetRecord]?
    @ObservationIgnored private var foldedFields: [PersistentIdentifier: FoldedSearchFields] = [:]
    @ObservationIgnored private var groupNames: [UUID: String] = [:]
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var remoteChangeTask: Task<Void, Never>?
    /// Full loads since launch, so tests can tell a save was applied incrementally.
    @ObservationIgnored private(set) var loadCount = 0
    @ObservationIgnored private let logger = Logger(subsystem: "app.typio.Typio", category: "LibraryIndex")

    private static let snippetEntity = Schema.entityName(for: Snippet.self)
    private static let groupEntity = Schema.entityName(for: SnippetGroup.self)
    /// Above this many changed snippets (an import, a reset) a full reload is simpler.
    private static let incrementalLimit = 200

    init(context: ModelContext) {
        self.context = context
        containerID = ObjectIdentifier(context.container)
        observers.append(NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: nil, queue: .main
        ) { [weak self, containerID] notification in
            guard SavedChanges.isFrom(notification, container: containerID) else { return }
            let changes = SavedChanges(notification)
            MainActor.assumeIsolated { self?.apply(changes) }
        })
        if CloudSync.isActive {
            // Changes from other Macs arrive without a local save.
            observers.append(NotificationCenter.default.addObserver(
                forName: .NSPersistentStoreRemoteChange, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleReloadForRemoteChanges() }
            })
        }
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: - Reading

    /// Every snippet, in a stable order. Reading this from a view makes the
    /// view follow `listRevision`.
    var records: [SnippetRecord] {
        _ = listRevision
        loadIfNeeded()
        if let orderedRecords { return orderedRecords }
        let ordered = recordsByID.values.sorted { $0.id < $1.id }
        orderedRecords = ordered
        return ordered
    }

    /// The same records, for readers that also follow usage (Quick Search).
    var recordsIncludingUsage: [SnippetRecord] {
        _ = revision
        return records
    }

    /// The records, or `nil` when the library couldn't be read. Sync must not
    /// take a failed read for an empty library: it would delete everything elsewhere.
    var recordsIfLoaded: [SnippetRecord]? {
        let records = recordsIncludingUsage
        return isLoaded ? records : nil
    }

    func groupName(for id: UUID?) -> String {
        id.flatMap { groupNames[$0] } ?? ""
    }

    /// A snippet's text folded for searching, made on first use and kept
    /// until the snippet or its group's name changes.
    func searchFields(for record: SnippetRecord) -> FoldedSearchFields {
        if let fields = foldedFields[record.persistentID] { return fields }
        let fields = FoldedSearchFields(
            name: record.name,
            shortcut: record.shortcut,
            group: groupName(for: record.groupID),
            content: record.content
        )
        foldedFields[record.persistentID] = fields
        return fields
    }

    // MARK: - Loading

    private func loadIfNeeded() {
        guard !isLoaded else { return }
        reload(notify: false)
    }

    private func reload(notify: Bool = true) {
        loadCount += 1
        let snippets: [Snippet]
        do {
            snippets = try context.fetch(FetchDescriptor<Snippet>())
        } catch {
            logger.error("Couldn't load the library: \(error)")
            // Tried again the next time the library is read.
            isLoaded = false
            return
        }
        isLoaded = true
        var records: [PersistentIdentifier: SnippetRecord] = [:]
        records.reserveCapacity(snippets.count)
        for snippet in snippets {
            records[snippet.persistentModelID] = SnippetRecord(snippet)
        }
        recordsByID = records
        orderedRecords = nil
        foldedFields.removeAll(keepingCapacity: true)
        refreshGroupNames()
        if notify {
            listRevision += 1
            revision += 1
        }
    }

    private func refreshGroupNames() {
        let groups = (try? context.fetch(FetchDescriptor<SnippetGroup>())) ?? []
        groupNames = Dictionary(groups.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// iCloud delivers changes in bursts; reload once per burst.
    private func scheduleReloadForRemoteChanges() {
        guard isLoaded else { return }
        remoteChangeTask?.cancel()
        remoteChangeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.reload()
        }
    }

    // MARK: - Saves

    private func apply(_ changes: SavedChanges) {
        guard isLoaded else { return }

        var changedSnippets: [PersistentIdentifier] = []
        var deletedSnippets: [PersistentIdentifier] = []
        var groupsChanged = false
        var groupsDeleted = false
        for id in changes.inserted + changes.updated {
            if id.entityName == Self.snippetEntity { changedSnippets.append(id) }
            if id.entityName == Self.groupEntity { groupsChanged = true }
        }
        for id in changes.deleted {
            if id.entityName == Self.snippetEntity { deletedSnippets.append(id) }
            if id.entityName == Self.groupEntity { groupsDeleted = true }
        }

        // Deleting a group ungroups its snippets, which a save may not list.
        guard changes.isComplete, !groupsDeleted,
              changedSnippets.count + deletedSnippets.count <= Self.incrementalLimit else {
            reload()
            return
        }

        var listChanged = false
        var anythingChanged = false
        if groupsChanged {
            // Group names are part of what search matches.
            refreshGroupNames()
            foldedFields.removeAll(keepingCapacity: true)
            listChanged = true
        }
        for id in deletedSnippets where recordsByID.removeValue(forKey: id) != nil {
            foldedFields[id] = nil
            listChanged = true
        }
        for id in changedSnippets {
            guard let snippet = context.model(for: id) as? Snippet, !snippet.isDeleted else {
                if recordsByID.removeValue(forKey: id) != nil { listChanged = true }
                continue
            }
            let record = SnippetRecord(snippet)
            guard let previous = recordsByID[id] else {
                recordsByID[id] = record
                listChanged = true
                continue
            }
            guard previous != record else { continue }
            recordsByID[id] = record
            anythingChanged = true
            if !previous.isListEquivalent(to: record) {
                foldedFields[id] = nil
                listChanged = true
            }
        }

        if listChanged {
            orderedRecords = nil
            listRevision += 1
        }
        if listChanged || anythingChanged {
            orderedRecords = nil
            revision += 1
        }
    }
}
