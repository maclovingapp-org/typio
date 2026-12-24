import AppKit
import CryptoKit
import Foundation
import Observation
import OSLog
import SwiftData
import TypioCore

/// Syncs the library through a folder that another app (Dropbox, Google
/// Drive, iCloud Drive, a shared drive) keeps the same on every Mac. No
/// accounts: Typio only reads and writes files.
///
/// A sync reads this Mac's library, merges it with every other Mac's file
/// (latest edit wins, see `SyncMerge`), writes this Mac's file, and applies
/// what arrived from elsewhere. It runs a few seconds after a change here,
/// and as soon as the folder changes, which the cloud app's download causes.
@MainActor
@Observable
final class FolderSync {
    enum Status: Equatable {
        case off
        case syncing
        case synced(Date)
        /// The folder is encrypted and this Mac doesn't have the key yet.
        case needsPassphrase
        case failed(String)
    }

    private(set) var status: Status = .off
    private(set) var folder: URL?
    /// Other Macs syncing through the folder, with when each last wrote.
    private(set) var otherMacs: [SyncDevice: Date] = [:]
    private(set) var isEncrypted = false

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let library: LibraryIndex
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let keyStore: SyncKeyStore
    @ObservationIgnored private let stateDirectory: URL
    @ObservationIgnored let device: SyncDevice
    @ObservationIgnored let stats: TypingStatsStore
    /// False in sample-data sessions, which must never touch a real sync folder.
    @ObservationIgnored let isAvailable: Bool
    /// Off in tests, which sync explicitly instead of on a timer or the folder watcher.
    @ObservationIgnored private let observesChanges: Bool
    @ObservationIgnored private let containerID: ObjectIdentifier
    @ObservationIgnored private let logger = Logger(subsystem: "app.typio.Typio", category: "FolderSync")

    @ObservationIgnored private var layout: SyncFolderLayout?
    @ObservationIgnored private var manifest: SyncFolderManifest?
    @ObservationIgnored private var key: SymmetricKey?
    @ObservationIgnored private var state = LocalState()
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var isSyncing = false
    @ObservationIgnored private var needsAnotherSync = false
    @ObservationIgnored private var forceNextWrite = false
    @ObservationIgnored private var lastSettings: [String: SyncValue] = [:]

    /// Called after settings arrived from another Mac (global shortcuts need reloading).
    @ObservationIgnored var onSettingsApplied: (() -> Void)?

    /// Waits this long after a change here, so a burst of edits writes once.
    static let localDelay: Duration = .seconds(3)
    static let folderDelay: Duration = .milliseconds(500)

    /// What this Mac remembers about the folder between launches.
    private struct LocalState: Codable {
        var folderID: UUID?
        /// The use counts this Mac last set from the all-Mac totals.
        var appliedUsage: [UUID: Int] = [:]
        /// The document this Mac last wrote: the baseline for spotting local
        /// changes. Kept in its own file, written off the main thread.
        var baseline: SyncDocument?

        private enum CodingKeys: String, CodingKey { case folderID, appliedUsage }
    }

    init(
        context: ModelContext,
        library: LibraryIndex,
        defaults: UserDefaults = .standard,
        keyStore: SyncKeyStore = KeychainSyncKeyStore(),
        stateDirectory: URL,
        device: SyncDevice,
        stats: TypingStatsStore? = nil,
        isAvailable: Bool = true,
        observesChanges: Bool = true
    ) {
        self.isAvailable = isAvailable
        self.observesChanges = observesChanges
        self.context = context
        self.library = library
        self.defaults = defaults
        self.keyStore = keyStore
        self.stateDirectory = stateDirectory
        self.device = device
        self.stats = stats ?? TypingStatsStore(context: context, device: device.id, defaults: defaults)
        containerID = ObjectIdentifier(context.container)
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: - Connecting

    /// Starts syncing with a folder the user chose. The first sync merges
    /// this Mac's library with whatever the folder already holds.
    func connect(to chosen: URL) async {
        guard isAvailable else { return }
        let layout = SyncFolderLayout(chosen: chosen)
        do {
            // Off the main thread: a file the cloud app hasn't downloaded yet can block
            // for a long time, and expansions need the main thread too.
            let manifest = try await Task.detached { try layout.prepare() }.value
            stop()
            self.layout = layout
            self.manifest = manifest
            folder = layout.root
            loadState()
            if state.folderID != manifest.folderID {
                // A different folder: start over, merging rather than assuming.
                state = LocalState(folderID: manifest.folderID)
                try? FileManager.default.removeItem(at: baselineURL)
                saveState()
            }
            // A bookmark follows the folder if it's moved or renamed.
            defaults.set(try layout.root.bookmarkData(), forKey: SettingsKey.syncFolderBookmark)
            startObserving()
            await syncNow()
        } catch {
            status = .failed(String(localized: "Couldn’t use that folder: \(error.localizedDescription)"))
        }
    }

    /// Asks for a folder to sync through, such as one inside Dropbox.
    static func chooseFolder(startingAt start: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Sync Here")
        panel.message = String(localized: "Choose a folder that Dropbox, Google Drive or iCloud Drive keeps in sync. Typio will keep its files in a “Typio Sync” folder inside it. On your other Macs, choose the same folder.")
        let cloud = URL.homeDirectory.appending(path: "Library/CloudStorage", directoryHint: .isDirectory)
        if let start {
            panel.directoryURL = start
        } else if FileManager.default.fileExists(atPath: cloud.path(percentEncoded: false)) {
            panel.directoryURL = cloud
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Resumes syncing with the folder chosen before, at launch.
    func resume() async {
        guard let bookmark = defaults.data(forKey: SettingsKey.syncFolderBookmark) else { return }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else {
            status = .failed(String(localized: "The sync folder can’t be found. Choose it again."))
            return
        }
        // Right after login the cloud app may not have brought the folder back yet.
        for delay in Self.resumeRetryDelays {
            await connect(to: url)
            guard layout == nil else { return }
            try? await Task.sleep(for: delay)
            guard layout == nil, defaults.data(forKey: SettingsKey.syncFolderBookmark) == bookmark else { return }
        }
        await connect(to: url)
    }

    static let resumeRetryDelays: [Duration] = [.seconds(15), .seconds(60), .seconds(300)]

    /// Stops syncing. This Mac keeps its library; the folder and other Macs are untouched.
    func disconnect() {
        stop()
        defaults.removeObject(forKey: SettingsKey.syncFolderBookmark)
        folder = nil
        layout = nil
        manifest = nil
        otherMacs = [:]
        status = .off
    }

    private func stop() {
        watcher?.stop()
        watcher = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        scheduled?.cancel()
    }

    // MARK: - Encryption

    /// Protects the folder with a passphrase. Other Macs ask for it once.
    func enableEncryption(passphrase: String) async throws {
        guard let layout, var manifest else { return }
        let (encryption, key) = try SyncCrypto.newEncryption(passphrase: passphrase)
        manifest.encryption = encryption
        try layout.writeManifest(manifest)
        keyStore.save(key, forFolder: manifest.folderID)
        self.manifest = manifest
        self.key = key
        isEncrypted = true
        try? resealSnapshots()
        forceNextWrite = true
        await syncNow()
    }

    func disableEncryption() async throws {
        guard let layout, var manifest else { return }
        manifest.encryption = nil
        try layout.writeManifest(manifest)
        keyStore.removeKey(forFolder: manifest.folderID)
        self.manifest = manifest
        key = nil
        isEncrypted = false
        forceNextWrite = true
        await syncNow()
    }

    /// Opens a folder another Mac encrypted. Returns false for a wrong passphrase.
    func unlock(passphrase: String) async -> Bool {
        guard let manifest, let encryption = manifest.encryption,
              let key = try? SyncCrypto.unlock(encryption, passphrase: passphrase) else { return false }
        keyStore.save(key, forFolder: manifest.folderID)
        self.key = key
        forceNextWrite = true
        await syncNow()
        return true
    }

    /// Makes sure the key matches the folder's current encryption.
    private func refreshEncryption() async throws {
        guard let layout else { return }
        let manifest = try await Task.detached { try layout.readManifest() }.value
        self.manifest = manifest
        isEncrypted = manifest.encryption != nil
        guard let encryption = manifest.encryption else {
            if key != nil { forceNextWrite = true }
            key = nil
            return
        }
        if let key, (try? SyncCrypto.isKey(key, for: encryption)) == true { return }
        let stored = keyStore.key(forFolder: manifest.folderID)
        if let stored, (try? SyncCrypto.isKey(stored, for: encryption)) == true {
            key = stored
            forceNextWrite = true
        } else {
            key = nil
        }
    }

    // MARK: - Syncing

    /// Syncs now, and once more afterwards if something changed meanwhile.
    func syncNow() async {
        guard let layout else { return }
        if isSyncing {
            needsAnotherSync = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }

        repeat {
            needsAnotherSync = false
            status = .syncing
            do {
                try await refreshEncryption()
                let local = try readLocal()
                let input = FolderSyncWork.Input(
                    layout: layout, device: device, key: key,
                    local: local.content, localUsage: local.usage, localStats: stats.history,
                    baseline: state.baseline, appliedUsage: state.appliedUsage,
                    forceWrite: forceNextWrite, pendingBaselineFile: pendingBaselineURL, now: .now
                )
                forceNextWrite = false
                let output = try await Task.detached(priority: .utility) { try FolderSyncWork.run(input) }.value
                try apply(output, readAtStart: local.content, usageAtStart: local.usage)
                otherMacs = output.otherMacs
                status = .synced(.now)
            } catch SyncError.needsPassphrase {
                status = .needsPassphrase
            } catch {
                logger.error("Sync failed: \(error)")
                status = .failed(error.localizedDescription)
            }
        } while needsAnotherSync
    }

    private func schedule(after delay: Duration) {
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    private func startObserving() {
        guard observesChanges, let layout else { return }
        watcher = FolderWatcher(folder: layout.root) { [weak self] paths in
            guard let self else { return }
            // This Mac's own writes don't need reading back.
            let own = layout.document(for: device.id).path(percentEncoded: false)
            if paths.allSatisfy({ $0 == own || $0.hasPrefix(own + ".") || $0.contains("/Snapshots/") }) { return }
            schedule(after: Self.folderDelay)
        }
        observers.append(NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self, containerID] notification in
            guard SavedChanges.isFrom(notification, container: containerID) else { return }
            MainActor.assumeIsolated { self?.schedule(after: Self.localDelay) }
        })
        lastSettings = currentSettings()
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let settings = self.currentSettings()
                guard settings != self.lastSettings else { return }
                self.lastSettings = settings
                self.schedule(after: Self.localDelay)
            }
        })
        // Catch up after sleep: the cloud app may have delivered changes while Typio couldn't run.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule(after: .seconds(5)) }
        })
    }

    // MARK: - Reading this Mac

    private func currentSettings() -> [String: SyncValue] {
        Dictionary(uniqueKeysWithValues: SyncedSettings.keys.map { ($0, SyncedSettings.value(forKey: $0, in: defaults)) })
    }

    /// This Mac's library as plain values, from the library index (already in
    /// memory) rather than SwiftData. Times are each item's own edit time,
    /// which only matters on first connection; `SyncMerge.stamp` sets the rest.
    private func readLocal() throws -> (content: SyncContent, usage: [UUID: SyncUsage]) {
        var content = SyncContent()
        var usage: [UUID: SyncUsage] = [:]
        // Anything missing here counts as deleted, so a failed read has to stop the sync.
        guard let records = library.recordsIfLoaded else { throw SyncError.libraryUnavailable }
        for record in records {
            content.snippets[record.id] = SyncSnippet(
                id: record.id, name: record.name, shortcut: record.shortcut, content: record.content, notes: record.notes,
                trigger: record.triggerOverride?.rawValue, isEnabled: record.isEnabled, isFavorite: record.isFavorite,
                trashedAt: record.trashedAt, groupID: record.groupID, kind: record.kind,
                createdAt: record.createdAt, updatedAt: record.updatedAt, modifiedAt: record.updatedAt
            )
            if record.usageCount > 0 || record.lastUsedAt != nil {
                usage[record.id] = SyncUsage(count: record.usageCount, lastUsedAt: record.lastUsedAt)
            }
        }
        for group in try context.fetch(FetchDescriptor<SnippetGroup>()) {
            content.groups[group.id] = SyncGroup(id: group.id, name: group.name, sortOrder: group.sortOrder, createdAt: group.createdAt, modifiedAt: group.updatedAt)
        }
        for exclusion in try context.fetch(FetchDescriptor<AppExclusion>()) {
            content.exclusions[exclusion.bundleIdentifier] = SyncExclusion(
                bundleIdentifier: exclusion.bundleIdentifier, displayName: exclusion.displayName,
                createdAt: exclusion.createdAt, modifiedAt: exclusion.createdAt
            )
        }
        for (key, value) in currentSettings() {
            // Settings have no edit time; on first connection, another Mac's win.
            content.settings[key] = SyncSetting(value: value, modifiedAt: .distantPast)
        }
        return (content, usage)
    }

    // MARK: - Applying the result

    /// Makes this Mac's library match the merged one, in a single save. Only
    /// snippets whose merged version differs from what this Mac had are
    /// fetched and changed. An item edited here while the sync ran is left
    /// alone; the next sync carries that newer edit out instead.
    private func apply(_ output: FolderSyncWork.Output, readAtStart start: SyncContent, usageAtStart: [UUID: SyncUsage]) throws {
        let target = output.content

        // Which snippets need changing, decided from plain values.
        var changing: [UUID] = []
        for (id, snippet) in target.snippets {
            let total = output.usage[id]
            let before = usageAtStart[id]
            let contentChanged = start.snippets[id].map { !$0.hasSameContent(as: snippet) } ?? true
            let usageChanged = (before?.count ?? 0) != (total?.count ?? 0) || before?.lastUsedAt != total?.lastUsedAt
            if contentChanged || usageChanged {
                changing.append(id)
            } else {
                state.appliedUsage[id] = total?.count ?? 0
            }
        }
        let removing = start.snippets.keys.filter { target.snippets[$0] == nil }
        let ids = changing + removing

        let groups = (try? context.fetch(FetchDescriptor<SnippetGroup>())) ?? []
        var groupsByID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Groups first, so snippets can join them.
        for (id, group) in target.groups {
            let existing = groupsByID[id]
            let current = existing.map { SyncGroup(id: $0.id, name: $0.name, sortOrder: $0.sortOrder, createdAt: $0.createdAt, modifiedAt: $0.updatedAt) }
            guard current.map({ !$0.hasSameContent(as: group) }) ?? true,
                  Self.untouched(current, since: start.groups[id]) else { continue }
            let model = existing ?? {
                let created = SnippetGroup(name: group.name, sortOrder: group.sortOrder)
                created.id = id
                context.insert(created)
                groupsByID[id] = created
                return created
            }()
            model.name = group.name
            model.sortOrder = group.sortOrder
            model.createdAt = group.createdAt
            model.updatedAt = group.modifiedAt
        }

        if !ids.isEmpty {
            let models = fetchSnippets(ids)
            for id in changing {
                guard let snippet = target.snippets[id] else { continue }
                let existing = models[id]
                guard Self.untouched(existing.map(syncSnippet), since: start.snippets[id]) else { continue }
                let model = existing ?? {
                    let created = Snippet()
                    created.id = id
                    context.insert(created)
                    return created
                }()
                if existing.map({ !syncSnippet($0).hasSameContent(as: snippet) }) ?? true {
                    model.name = snippet.name
                    model.shortcut = snippet.shortcut
                    model.content = snippet.content
                    model.notes = snippet.notes
                    model.triggerOverrideRaw = snippet.trigger
                    model.isEnabled = snippet.isEnabled
                    model.isFavorite = snippet.isFavorite
                    model.trashedAt = snippet.trashedAt
                    model.group = snippet.groupID.flatMap { groupsByID[$0] }
                    model.kindRaw = snippet.kind
                    model.createdAt = snippet.createdAt
                    model.updatedAt = snippet.updatedAt
                }
                let total = output.usage[id]
                model.usageCount = total?.count ?? 0
                model.lastUsedAt = total?.lastUsedAt
                state.appliedUsage[id] = model.usageCount
            }
            // Deleted elsewhere, or copies of a snippet the folder already had.
            for id in removing {
                guard let model = models[id] else { continue }
                guard output.duplicates.contains(id) || Self.untouched(syncSnippet(model), since: start.snippets[id]) else { continue }
                context.delete(model)
                state.appliedUsage[id] = nil
            }
        }
        for (id, model) in groupsByID where target.groups[id] == nil && start.groups[id] != nil {
            context.delete(model)
        }

        let exclusions = (try? context.fetch(FetchDescriptor<AppExclusion>())) ?? []
        let exclusionsByID = Dictionary(exclusions.map { ($0.bundleIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, exclusion) in target.exclusions where exclusionsByID[id] == nil {
            context.insert(AppExclusion(bundleIdentifier: id, displayName: exclusion.displayName))
        }
        for (id, model) in exclusionsByID where target.exclusions[id] == nil && start.exclusions[id] != nil {
            context.delete(model)
        }

        stats.apply(output.stats)

        guard context.saveChanges() else { throw SyncError.libraryUnavailable }

        var settingsChanged = false
        for (key, setting) in target.settings where SyncedSettings.value(forKey: key, in: defaults) != setting.value {
            SyncedSettings.set(setting.value, forKey: key, in: defaults)
            settingsChanged = true
        }
        if settingsChanged {
            lastSettings = currentSettings()
            onSettingsApplied?()
        }

        if output.didWrite {
            // Atomic, and replaces the old one.
            guard rename(pendingBaselineURL.path(percentEncoded: false), baselineURL.path(percentEncoded: false)) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        state.baseline = output.document
        saveState()
    }

    private static func untouched<Item: SyncItem>(_ current: Item?, since atStart: Item?) -> Bool {
        switch (current, atStart) {
        case (nil, nil): true
        case let (current?, atStart?): current.hasSameContent(as: atStart)
        default: false
        }
    }

    /// The snippets with these identifiers, fetched in one query.
    private func fetchSnippets(_ ids: [UUID]) -> [UUID: Snippet] {
        let wanted = ids
        let descriptor = FetchDescriptor<Snippet>(predicate: #Predicate { wanted.contains($0.id) })
        let models = (try? context.fetch(descriptor)) ?? []
        return Dictionary(models.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func syncSnippet(_ snippet: Snippet) -> SyncSnippet {
        SyncSnippet(
            id: snippet.id, name: snippet.name, shortcut: snippet.shortcut, content: snippet.content, notes: snippet.notes,
            trigger: snippet.triggerOverrideRaw, isEnabled: snippet.isEnabled, isFavorite: snippet.isFavorite,
            trashedAt: snippet.trashedAt, groupID: snippet.group?.id, kind: snippet.kindRaw,
            createdAt: snippet.createdAt, updatedAt: snippet.updatedAt, modifiedAt: snippet.updatedAt
        )
    }

    // MARK: - Snapshots

    struct Snapshot: Identifiable, Hashable {
        let url: URL
        let date: Date
        let macName: String
        var id: URL { url }
    }

    /// Every Mac's daily snapshots, newest first.
    func snapshots() -> [Snapshot] {
        guard let layout else { return [] }
        let entries = (try? FileManager.default.contentsOfDirectory(at: layout.snapshots, includingPropertiesForKeys: nil)) ?? []
        return entries.compactMap { url in
            guard url.pathExtension == SyncFolderLayout.snapshotExtension, let date = FolderSyncWork.snapshotDate(url) else { return nil }
            var name = url.deletingPathExtension().lastPathComponent.dropFirst(11)
            if let open = name.lastIndex(of: "(") { name = name[..<open] }
            return Snapshot(url: url, date: date, macName: name.trimmingCharacters(in: .whitespaces))
        }
        .sorted { $0.date > $1.date }
    }

    /// Brings back deleted snippets and earlier versions of edited ones from a
    /// snapshot. Snippets added since are kept. Restored snippets count as
    /// edited now, so they win on every Mac.
    func restore(_ snapshot: Snapshot) async throws -> Int {
        var data = try Data(contentsOf: snapshot.url)
        if SyncCrypto.isSealed(data) {
            guard let key else { throw SyncError.needsPassphrase }
            data = try SyncCrypto.open(data, with: key)
        }
        let library = try TypioExportFormat.read(data)
        let store = SnippetStore(context: context)
        var groupsByID = Dictionary(store.groups().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for group in library.groups where groupsByID[group.id] == nil {
            let created = SnippetGroup(name: group.name, sortOrder: group.sortOrder)
            created.id = group.id
            context.insert(created)
            groupsByID[group.id] = created
        }
        var restored = 0
        let now = Date.now
        for item in library.snippets {
            let model = store.snippet(withID: item.id) ?? {
                let created = Snippet()
                created.id = item.id
                created.createdAt = item.createdAt
                context.insert(created)
                return created
            }()
            let unchanged = model.name == item.name && model.shortcut == item.shortcut && model.content == item.content
                && model.notes == item.notes && model.trashedAt == nil && model.group?.id == item.groupID
            guard !unchanged else { continue }
            model.name = item.name
            model.shortcut = item.shortcut
            model.content = item.content
            model.notes = item.notes
            model.triggerOverrideRaw = item.trigger
            model.isEnabled = item.isEnabled
            model.isFavorite = item.isFavorite
            model.trashedAt = nil
            model.group = item.groupID.flatMap { groupsByID[$0] }
            model.updatedAt = now
            restored += 1
        }
        context.saveChanges()
        await syncNow()
        return restored
    }

    private func resealSnapshots() throws {
        guard let layout, let key else { return }
        let suffix = "(\(device.id.uuidString.prefix(8))).\(SyncFolderLayout.snapshotExtension)"
        for url in try FileManager.default.contentsOfDirectory(at: layout.snapshots, includingPropertiesForKeys: nil)
        where url.lastPathComponent.hasSuffix(suffix) {
            let data = try Data(contentsOf: url)
            guard !SyncCrypto.isSealed(data) else { continue }
            try SyncCrypto.seal(data, with: key).write(to: url, options: .atomic)
        }
    }

    // MARK: - Local state

    private var stateURL: URL { stateDirectory.appending(path: "folder-sync.json") }
    private var baselineURL: URL { stateDirectory.appending(path: "last-written.\(SyncFolderLayout.documentExtension)") }

    private var pendingBaselineURL: URL { stateDirectory.appending(path: "pending.\(SyncFolderLayout.documentExtension)") }

    private func loadState() {
        guard let data = try? Data(contentsOf: stateURL), var saved = try? JSONDecoder().decode(LocalState.self, from: data) else {
            state = LocalState()
            return
        }
        saved.baseline = (try? Data(contentsOf: baselineURL)).flatMap { try? SyncDocument.decode($0) }
        state = saved
    }

    private func saveState() {
        do {
            try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
        } catch {
            logger.error("Couldn't save sync state: \(error)")
        }
    }
}
