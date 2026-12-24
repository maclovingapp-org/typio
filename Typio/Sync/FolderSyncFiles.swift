import CryptoKit
import Foundation
import TypioCore

/// The layout of a sync folder:
///
///     Typio Sync/
///       folder.json                  which folder this is, and its encryption
///       Macs/<id>.typio-sync         one file per Mac, written only by that Mac
///       Snapshots/<date> <Mac>.typio-snapshot   daily backups, kept 30 days
///
/// Snapshots are ordinary Typio exports (sealed when the folder is
/// encrypted), so they can also be imported by hand.
nonisolated struct SyncFolderLayout: Sendable {
    static let folderName = "Typio Sync"
    static let documentExtension = "typio-sync"
    static let snapshotExtension = "typio-snapshot"
    static let snapshotLifetime: TimeInterval = 30 * 24 * 60 * 60

    let root: URL

    /// A chosen folder: either a "Typio Sync" folder itself, or one to hold it.
    init(chosen: URL) {
        let isSyncFolder = chosen.lastPathComponent == Self.folderName
            || FileManager.default.fileExists(atPath: chosen.appending(path: "folder.json").path(percentEncoded: false))
        root = isSyncFolder ? chosen : chosen.appending(path: Self.folderName, directoryHint: .isDirectory)
    }

    var manifest: URL { root.appending(path: "folder.json") }
    var macs: URL { root.appending(path: "Macs", directoryHint: .isDirectory) }
    var snapshots: URL { root.appending(path: "Snapshots", directoryHint: .isDirectory) }

    func document(for device: UUID) -> URL {
        macs.appending(path: "\(device.uuidString).\(Self.documentExtension)")
    }

    /// Creates the folder and its manifest if this is the first Mac to use it.
    func prepare() throws -> SyncFolderManifest {
        let files = FileManager.default
        try files.createDirectory(at: macs, withIntermediateDirectories: true)
        try files.createDirectory(at: snapshots, withIntermediateDirectories: true)
        // Only a folder without a manifest gets a new one. One that's there but can't be
        // read yet (still downloading, say) must not be replaced: the new manifest would
        // say the folder isn't encrypted, and every Mac would write its library in the clear.
        if let manifest = try existingManifest() { return manifest }
        let manifest = SyncFolderManifest()
        try manifest.encoded().write(to: self.manifest, options: .atomic)
        return manifest
    }

    private func existingManifest() throws -> SyncFolderManifest? {
        let files = FileManager.default
        if files.fileExists(atPath: manifest.path(percentEncoded: false)) { return try readManifest() }
        // iCloud Drive's stand-in for a file it hasn't downloaded.
        if files.fileExists(atPath: root.appending(path: ".folder.json.icloud").path(percentEncoded: false)) {
            try? files.startDownloadingUbiquitousItem(at: manifest)
            throw SyncError.stillDownloading
        }
        // Encrypted files without a manifest: it hasn't arrived yet.
        let documents = try files.contentsOfDirectory(at: macs, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == Self.documentExtension }
        if documents.contains(where: { SyncCrypto.isSealed(fileAt: $0) }) { throw SyncError.stillDownloading }
        return nil
    }

    func readManifest() throws -> SyncFolderManifest {
        try SyncFolderManifest.decode(Data(contentsOf: manifest))
    }

    func writeManifest(_ manifest: SyncFolderManifest) throws {
        try manifest.encoded().write(to: self.manifest, options: .atomic)
    }
}

/// One sync, done away from the main thread: everything here is file work
/// and merging plain values.
nonisolated enum FolderSyncWork {
    struct Input: Sendable {
        let layout: SyncFolderLayout
        let device: SyncDevice
        let key: SymmetricKey?
        /// This Mac's library as read just now, not yet stamped.
        let local: SyncContent
        /// Each snippet's use count on this Mac now, and when last used.
        let localUsage: [UUID: SyncUsage]
        /// The typing history this Mac knows of.
        let localStats: TypingStatsHistory
        /// What this Mac last wrote, or `nil` on first connection.
        let baseline: SyncDocument?
        /// The totals this Mac last set locally, to tell its own new uses apart.
        let appliedUsage: [UUID: Int]
        let forceWrite: Bool
        /// Where this Mac's own copy of what it writes goes. It becomes the next
        /// sync's baseline only once the merged library has been saved here.
        let pendingBaselineFile: URL
        let now: Date
    }

    struct Output: Sendable {
        /// The merged library this Mac should now have.
        let content: SyncContent
        /// Use counts summed over every Mac.
        let usage: [UUID: SyncUsage]
        /// Typing history merged from every Mac.
        let stats: TypingStatsHistory
        /// Local snippets that turned out to be copies of ones in the folder.
        let duplicates: Set<UUID>
        /// What this Mac's file now holds: the next sync's baseline.
        let document: SyncDocument
        /// Whether this sync wrote the file, and so left a pending baseline.
        let didWrite: Bool
        let otherMacs: [SyncDevice: Date]
        let skippedFiles: Int
    }

    static func run(_ input: Input) throws -> Output {
        let manifest = try input.layout.readManifest()
        if manifest.encryption != nil, input.key == nil { throw SyncError.needsPassphrase }

        let remotes = try readOtherMacs(input)
        let remoteContents = remotes.documents.map(\.content)

        var local = SyncMerge.stamp(input.local, against: input.baseline?.content, now: input.now)
        var duplicates: Set<UUID> = []
        if input.baseline == nil {
            if remoteContents.isEmpty {
                // A new folder: this Mac's settings become everyone's.
                local.settings = local.settings.mapValues { SyncSetting(value: $0.value, modifiedAt: input.now) }
            } else {
                duplicates = SyncMerge.duplicatesOnFirstConnection(local: local, folder: SyncMerge.merge(remoteContents))
                for id in duplicates { local.snippets[id] = nil }
            }
        }
        let merged = SyncMerge.pruned(SyncMerge.merge([local] + remoteContents), now: input.now)

        // This Mac's own uses. On first connection every local use is its own.
        // After that: its previous count, plus however much the local count
        // grew since sync last set it to the all-Mac total.
        var ownUsage: [UUID: SyncUsage] = [:]
        for (id, use) in input.localUsage where merged.snippets[id] != nil {
            let count: Int
            if let baseline = input.baseline {
                let sinceLastSync = max(0, use.count - (input.appliedUsage[id] ?? 0))
                count = (baseline.usage[id]?.count ?? 0) + sinceLastSync
            } else {
                count = use.count
            }
            if count > 0 { ownUsage[id] = SyncUsage(count: count, lastUsedAt: use.lastUsedAt) }
        }
        let usage = SyncMerge.totalUsage([ownUsage] + remotes.documents.map(\.usage))

        let stats = TypingStatsHistory.merge([input.localStats] + remotes.documents.map(\.stats))

        var document = SyncDocument(device: input.device, writtenAt: input.now, content: merged, usage: ownUsage, stats: stats)
        let changed = input.baseline.map { $0.content != merged || $0.usage != ownUsage || $0.stats != stats } ?? true
        let didWrite = changed || input.forceWrite
        if didWrite {
            try write(document, input)
        } else if let baseline = input.baseline {
            document = baseline
        }
        try takeSnapshotIfDue(merged, input)

        return Output(
            content: merged,
            usage: usage,
            stats: stats,
            duplicates: duplicates,
            document: document,
            didWrite: didWrite,
            otherMacs: Dictionary(remotes.documents.map { ($0.device, $0.writtenAt) }, uniquingKeysWith: { max($0, $1) }),
            skippedFiles: remotes.skipped
        )
    }

    // MARK: - Reading

    private static func readOtherMacs(_ input: Input) throws -> (documents: [SyncDocument], skipped: Int) {
        let files = FileManager.default
        let entries = (try? files.contentsOfDirectory(at: input.layout.macs, includingPropertiesForKeys: nil)) ?? []
        let ownName = input.layout.document(for: input.device.id).lastPathComponent
        var documents: [SyncDocument] = []
        var skipped = 0
        for url in entries {
            let name = url.lastPathComponent
            // iCloud Drive leaves ".<name>.icloud" placeholders for files it
            // hasn't downloaded; ask for the file, and the watcher fires when it arrives.
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                let real = url.deletingLastPathComponent().appending(path: String(name.dropFirst().dropLast(".icloud".count)))
                try? files.startDownloadingUbiquitousItem(at: real)
                continue
            }
            guard url.pathExtension == SyncFolderLayout.documentExtension, name != ownName else { continue }
            do {
                var data = try Data(contentsOf: url)
                if SyncCrypto.isSealed(data) {
                    guard let key = input.key else { throw SyncError.needsPassphrase }
                    data = try SyncCrypto.open(data, with: key)
                } else if input.key != nil {
                    // Nothing vouches for an unprotected file in an encrypted folder: anyone
                    // who can write there could plant snippets. A Mac that hasn't entered the
                    // passphrase yet writes a sealed file as soon as it has.
                    skipped += 1
                    continue
                }
                let document = try SyncDocument.decode(data)
                guard document.device.id != input.device.id else { continue }
                documents.append(document)
            } catch SyncError.newerVersion(let version) {
                throw SyncError.newerVersion(version)
            } catch {
                // A file mid-download or damaged: skip it this time.
                skipped += 1
            }
        }
        return (documents, skipped)
    }

    // MARK: - Writing

    private static func sealIfNeeded(_ data: Data, _ input: Input) throws -> Data {
        guard let key = input.key else { return data }
        return try SyncCrypto.seal(data, with: key)
    }

    /// Writes this Mac's file to the folder, and the same bytes, unsealed, to
    /// its own copy (the baseline next time), encoding the library once.
    ///
    /// The copy waits under another name until the merged library is saved. If
    /// Typio quit in between with the baseline already in place, everything that
    /// had just arrived from other Macs would look deleted here at the next
    /// launch, and the deletion would spread to them.
    private static func write(_ document: SyncDocument, _ input: Input) throws {
        let plain = try document.encoded()
        try sealIfNeeded(plain, input).write(to: input.layout.document(for: input.device.id), options: .atomic)
        try FileManager.default.createDirectory(at: input.pendingBaselineFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try plain.write(to: input.pendingBaselineFile, options: .atomic)
    }

    /// One snapshot per Mac per day, as a regular Typio export; older ones are removed.
    private static func takeSnapshotIfDue(_ content: SyncContent, _ input: Input) throws {
        let day = input.now.formatted(.iso8601.year().month().day())
        let suffix = "(\(input.device.id.uuidString.prefix(8))).\(SyncFolderLayout.snapshotExtension)"
        let name = "\(day) \(sanitized(input.device.name)) \(suffix)"
        let url = input.layout.snapshots.appending(path: name)
        let files = FileManager.default

        if !files.fileExists(atPath: url.path(percentEncoded: false)) {
            let data = try sealIfNeeded(TypioExportFormat.write(portable(content), exportedAt: input.now), input)
            try data.write(to: url, options: .atomic)
        }

        let cutoff = input.now.addingTimeInterval(-SyncFolderLayout.snapshotLifetime)
        for entry in (try? files.contentsOfDirectory(at: input.layout.snapshots, includingPropertiesForKeys: nil)) ?? []
        where entry.lastPathComponent.hasSuffix(suffix) {
            if let date = snapshotDate(entry), date < cutoff { try? files.removeItem(at: entry) }
        }
    }

    static func snapshotDate(_ url: URL) -> Date? {
        let day = String(url.lastPathComponent.prefix(10))
        return try? Date(day + "T12:00:00Z", strategy: .iso8601)
    }

    private static func sanitized(_ name: String) -> String {
        String(name.map { "/:\\".contains($0) ? "-" : $0 }).trimmingCharacters(in: .whitespaces)
    }

    static func portable(_ content: SyncContent) -> PortableLibrary {
        PortableLibrary(
            groups: content.groups.values.sorted { $0.sortOrder < $1.sortOrder }
                .map { PortableLibrary.Group(id: $0.id, name: $0.name, sortOrder: $0.sortOrder) },
            snippets: content.snippets.values.filter { $0.trashedAt == nil }.sorted { $0.createdAt < $1.createdAt }
                .map {
                    PortableLibrary.Snippet(
                        id: $0.id, name: $0.name, shortcut: $0.shortcut, content: $0.content, notes: $0.notes,
                        groupID: $0.groupID, trigger: $0.trigger, isEnabled: $0.isEnabled, isFavorite: $0.isFavorite,
                        kind: $0.kind, createdAt: $0.createdAt, updatedAt: $0.updatedAt
                    )
                }
        )
    }
}
