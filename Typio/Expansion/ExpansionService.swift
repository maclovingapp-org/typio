import AppKit
import Carbon.HIToolbox
import CoreData
import Observation
import OSLog
import SwiftData
import TypioCore

/// Runs system-wide expansion and reports its state to the UI.
///
/// Keeps the keystroke monitor in sync with everything that affects it:
/// the snippet library, settings, app exclusions, the frontmost app, the
/// keyboard input source and Accessibility permission.
@MainActor
@Observable
final class ExpansionService {
    enum Status: Equatable {
        /// Waiting for Accessibility permission.
        case needsPermission
        /// Turned off by the user.
        case paused
        /// Watching for shortcuts.
        case active
        /// Permission is granted but the keyboard monitor couldn't start.
        case unavailable
    }

    /// Starts from the permission's real state, so the UI doesn't flash
    /// "needs permission" before `start()` runs just after launch.
    private(set) var status: Status = .needsPermission {
        didSet { watchSecureInput(status == .active) }
    }
    let permission = AccessibilityPermission()

    /// The app holding macOS Secure Input while it's on. Nothing can expand
    /// then, so the menu bar and sidebar say which app to deal with.
    private(set) var secureInputHolder: SecureInput.Holder?

    /// True when shortcuts are actually expanding right now.
    var isExpanding: Bool { status == .active && secureInputHolder == nil }

    /// Lets shortcuts expand inside Typio itself, only while onboarding
    /// invites the user to try their first snippet.
    var allowsExpansionInTypio = false {
        didSet { if allowsExpansionInTypio != oldValue { refreshFrontmostApp() } }
    }

    /// The user's on/off switch, persisted across launches.
    var isEnabled: Bool = SettingsSnapshot.current.isEnabled {
        didSet {
            guard isEnabled != oldValue else { return }
            UserDefaults.standard.set(isEnabled, forKey: SettingsKey.expansionEnabled)
            updateStatus()
        }
    }

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let containerID: ObjectIdentifier
    @ObservationIgnored private let monitor: KeystrokeMonitor
    @ObservationIgnored private let injector: TextInjector
    @ObservationIgnored private let sound = ExpansionSound()
    @ObservationIgnored private let stats: TypingStatsStore
    @ObservationIgnored private let logger = Logger(subsystem: "app.typio.Typio", category: "Expansion")
    @ObservationIgnored private var excludedBundleIdentifiers: Set<String> = []
    /// Each observer with the center it was added to, so they can be removed.
    @ObservationIgnored private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    @ObservationIgnored private var isMonitorRunning = false
    @ObservationIgnored private var settingsSnapshot = SettingsSnapshot.current
    /// What the matcher was built from, by persistent identifier, so a save
    /// can be applied without refetching the whole library.
    @ObservationIgnored private(set) var indexedEntries: [PersistentIdentifier: ExpansionEntry] = [:]
    @ObservationIgnored private var indexedCaseSensitivity: Bool?
    /// Full rebuilds since launch, so tests can tell a save was applied incrementally.
    @ObservationIgnored private(set) var fullRebuildCount = 0
    @ObservationIgnored private var remoteChangeTask: Task<Void, Never>?
    /// Polls Secure Input while expansion is active; macOS posts no notification for it.
    @ObservationIgnored private var secureInputTimer: Timer?
    @ObservationIgnored var readSecureInput: () -> SecureInput.Holder? = SecureInput.current

    init(container: ModelContainer, stats: TypingStatsStore? = nil) {
        context = container.mainContext
        self.stats = stats ?? TypingStatsStore(context: container.mainContext, device: SyncDevice.current.id)
        containerID = ObjectIdentifier(container)
        injector = TextInjector(clipboard: ClipboardGuard())
        monitor = KeystrokeMonitor(injector: injector)
        if permission.isGranted { status = isEnabled ? .active : .paused }
        monitor.onExpansion = { [weak self] id, charactersSaved in
            Task { @MainActor in self?.didExpand(snippetWithID: id, charactersSaved: charactersSaved) }
        }
    }

    // MARK: - Inserting

    /// Inserts a snippet at the caret of the frontmost app, as Quick Search does.
    func insert(snippetWithID id: UUID) {
        guard let snippet = snippet(withID: id) else { return }
        let job = TextInjector.Job(
            snippetID: id,
            typed: "",
            text: snippet.content,
            delimiter: nil,
            waitsForKeystroke: false,
            bundleIdentifier: NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        )
        injector.perform(job) { [weak self] charactersSaved in
            guard let charactersSaved else { return }
            Task { @MainActor in self?.didExpand(snippetWithID: id, charactersSaved: charactersSaved) }
        }
    }

    private func didExpand(snippetWithID id: UUID, charactersSaved: Int) {
        sound.play()
        recordUse(ofSnippetWithID: id, charactersSaved: charactersSaved)
    }

    /// Powers "Recent Snippets" and the stats. Usage isn't an edit, so
    /// `updatedAt` is left alone.
    func recordUse(ofSnippetWithID id: UUID, charactersSaved: Int) {
        stats.record(snippetID: id, charactersSaved: charactersSaved)
        if let snippet = snippet(withID: id) {
            snippet.usageCount += 1
            snippet.lastUsedAt = .now
        }
        context.saveChanges()
    }

    private func snippet(withID id: UUID) -> Snippet? {
        var descriptor = FetchDescriptor<Snippet>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    isolated deinit {
        secureInputTimer?.invalidate()
        for observer in observers { observer.center.removeObserver(observer.token) }
    }

    private func observe(
        _ center: NotificationCenter,
        forName name: Notification.Name,
        object: Any?,
        queue: OperationQueue?,
        using block: @escaping @Sendable (Notification) -> Void
    ) -> (center: NotificationCenter, token: NSObjectProtocol) {
        (center, center.addObserver(forName: name, object: object, queue: queue, using: block))
    }

    // MARK: - Lifecycle

    func start() {
        permission.startMonitoring()
        startIndexing()
        observeFrontmostApp()
        observeInputSource()
        refreshInputSource()
        refreshFrontmostApp()
        observePermission()
    }

    /// Builds the shortcut index and keeps it in step with the library and
    /// settings. Separate from `start()` so tests can exercise it without
    /// installing a keyboard tap.
    func startIndexing() {
        observeLibrary()
        observeSettings()
        rebuildIndex()
    }

    private func observePermission() {
        withObservationTracking {
            _ = permission.isGranted
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.updateStatus()
                self?.observePermission()
            }
        }
        updateStatus()
    }

    /// Starts or stops the monitor to match permission and the user's switch.
    /// Debug sessions with sample data never watch the keyboard unless asked
    /// to with `-TypioDebugExpansion YES`. Debug builds share the installed
    /// app's signature, and so its Accessibility permission, and their sample
    /// shortcuts must not expand in the user's apps alongside the real Typio.
    private static var watchesKeyboard: Bool {
        #if DEBUG
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "TypioUseSampleData") {
            return defaults.bool(forKey: "TypioDebugExpansion")
        }
        #endif
        return true
    }

    private func updateStatus() {
        guard permission.isGranted else {
            stopMonitor()
            status = .needsPermission
            return
        }
        guard Self.watchesKeyboard else {
            status = .paused
            return
        }
        if !isMonitorRunning {
            isMonitorRunning = monitor.start()
        }
        guard isMonitorRunning else {
            status = .unavailable
            return
        }
        monitor.setEnabled(isEnabled)
        status = isEnabled ? .active : .paused
    }

    /// Changes in `status` start or stop the Secure Input check.
    private func watchSecureInput(_ isActive: Bool) {
        guard isActive else {
            secureInputTimer?.invalidate()
            secureInputTimer = nil
            secureInputHolder = nil
            return
        }
        refreshSecureInput()
        guard secureInputTimer == nil else { return }
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSecureInput() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        secureInputTimer = timer
    }

    func refreshSecureInput() {
        let holder = readSecureInput()
        guard holder != secureInputHolder else { return }
        if let holder {
            logger.notice("Secure Input is on (held by \(holder.appName ?? "an unknown process", privacy: .public)); shortcuts can't expand")
        } else {
            logger.notice("Secure Input is off; shortcuts expand again")
        }
        secureInputHolder = holder
    }

    private func stopMonitor() {
        guard isMonitorRunning else { return }
        monitor.stop()
        isMonitorRunning = false
    }

    // MARK: - Library

    private func observeLibrary() {
        observers.append(observe(NotificationCenter.default,
            forName: ModelContext.didSave, object: nil, queue: .main
        ) { [weak self, containerID] notification in
            guard SavedChanges.isFrom(notification, container: containerID) else { return }
            let changes = SavedChanges(notification)
            MainActor.assumeIsolated { self?.libraryDidSave(changes) }
        })
        guard CloudSync.isActive else { return }
        // Changes from other Macs arrive through iCloud without a local save.
        observers.append(observe(NotificationCenter.default,
            forName: .NSPersistentStoreRemoteChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRemoteChangeHandling() }
        })
        SyncMaintenance.mergeDuplicates(in: context)
    }

    /// iCloud delivers changes in bursts; handle each burst once.
    private func scheduleRemoteChangeHandling() {
        remoteChangeTask?.cancel()
        remoteChangeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            SyncMaintenance.mergeDuplicates(in: context)
            stats.reload()
            rebuildIndex()
        }
    }

    private static let snippetEntity = Schema.entityName(for: Snippet.self)
    private static let exclusionEntity = Schema.entityName(for: AppExclusion.self)
    /// Above this many changed snippets (an import, a reset) a full reload is simpler and as fast.
    private static let incrementalLimit = 200

    /// Applies a save to the index. Most saves (usage counts after an
    /// expansion, notes, names, favorites, groups) don't change what can
    /// expand, so they cost a dictionary comparison instead of refetching
    /// the library, which takes over 100 ms with thousands of snippets.
    private func libraryDidSave(_ changes: SavedChanges) {
        var changedSnippets: [PersistentIdentifier] = []
        var deletedSnippets: [PersistentIdentifier] = []
        var exclusionsChanged = false
        for id in changes.inserted + changes.updated {
            if id.entityName == Self.snippetEntity { changedSnippets.append(id) }
            if id.entityName == Self.exclusionEntity { exclusionsChanged = true }
        }
        for id in changes.deleted {
            if id.entityName == Self.snippetEntity { deletedSnippets.append(id) }
            if id.entityName == Self.exclusionEntity { exclusionsChanged = true }
        }

        guard changes.isComplete, changedSnippets.count + deletedSnippets.count <= Self.incrementalLimit else {
            rebuildIndex()
            return
        }
        if exclusionsChanged { refreshExclusions() }
        guard !changedSnippets.isEmpty || !deletedSnippets.isEmpty else { return }

        var entries = indexedEntries
        for id in deletedSnippets { entries[id] = nil }
        let defaultTrigger = settingsSnapshot.defaultTrigger
        for id in changedSnippets {
            guard let snippet = context.model(for: id) as? Snippet else { continue }
            entries[id] = snippet.isDeleted ? nil : Self.entry(for: snippet, defaultTrigger: defaultTrigger)
        }
        apply(entries)
    }

    /// Reloads the whole index. Runs at launch, after settings that affect
    /// every snippet change, after synced changes and after large saves.
    func rebuildIndex() {
        fullRebuildCount += 1
        var descriptor = FetchDescriptor<Snippet>(predicate: #Predicate { $0.trashedAt == nil && $0.isEnabled })
        descriptor.propertiesToFetch = [\.id, \.shortcut, \.content, \.triggerOverrideRaw, \.isEnabled, \.trashedAt]
        let snippets: [Snippet]
        do {
            snippets = try context.fetch(descriptor)
        } catch {
            // Keep the current index rather than stop every shortcut expanding.
            logger.error("Couldn't load snippets for the shortcut index: \(error)")
            return
        }
        let defaultTrigger = settingsSnapshot.defaultTrigger
        var entries: [PersistentIdentifier: ExpansionEntry] = [:]
        entries.reserveCapacity(snippets.count)
        for snippet in snippets {
            if let entry = Self.entry(for: snippet, defaultTrigger: defaultTrigger) {
                entries[snippet.persistentModelID] = entry
            }
        }
        apply(entries)
        refreshExclusions()
    }

    /// Swaps in a new matcher, but only when something that affects expansion
    /// changed: swapping clears half-typed shortcuts.
    private func apply(_ entries: [PersistentIdentifier: ExpansionEntry]) {
        let isCaseSensitive = settingsSnapshot.isCaseSensitive
        guard entries != indexedEntries || isCaseSensitive != indexedCaseSensitivity else { return }
        indexedEntries = entries
        indexedCaseSensitivity = isCaseSensitive
        let ordered = entries.values.sorted { $0.id < $1.id }
        monitor.update(matcher: ShortcutMatcher(entries: ordered, isCaseSensitive: isCaseSensitive))
    }

    private func refreshExclusions() {
        let exclusions = (try? context.fetch(FetchDescriptor<AppExclusion>())) ?? []
        let excluded = Set(exclusions.map(\.bundleIdentifier))
        if excluded != excludedBundleIdentifiers {
            excludedBundleIdentifiers = excluded
            refreshFrontmostApp()
        }
    }

    /// The snippets that can expand, in a stable order. Trashed and disabled
    /// snippets are left out here too, so this is correct for any input.
    static func expansionEntries(for snippets: [Snippet], defaultTrigger: ExpansionTrigger) -> [ExpansionEntry] {
        snippets.compactMap { entry(for: $0, defaultTrigger: defaultTrigger) }.sorted { $0.id < $1.id }
    }

    /// What a snippet contributes to the index, or `nil` if it can't expand.
    /// Each property is read once: SwiftData property access is slow enough
    /// to dominate when repeated across thousands of snippets.
    static func entry(for snippet: Snippet, defaultTrigger: ExpansionTrigger) -> ExpansionEntry? {
        guard snippet.trashedAt == nil, snippet.isEnabled else { return nil }
        let shortcut = snippet.shortcut
        guard !shortcut.isEmpty else { return nil }
        return ExpansionEntry(
            id: snippet.id,
            shortcut: shortcut,
            trigger: snippet.effectiveTrigger(default: defaultTrigger),
            content: snippet.content
        )
    }

    // MARK: - Settings

    private struct SettingsSnapshot: Equatable {
        var defaultTrigger: ExpansionTrigger
        var isCaseSensitive: Bool
        var isEnabled: Bool

        static var current: SettingsSnapshot {
            let defaults = UserDefaults.standard
            return SettingsSnapshot(
                defaultTrigger: defaults.string(forKey: SettingsKey.defaultTrigger).flatMap(ExpansionTrigger.init) ?? .default,
                isCaseSensitive: defaults.object(forKey: SettingsKey.caseSensitiveShortcuts) as? Bool ?? true,
                isEnabled: defaults.object(forKey: SettingsKey.expansionEnabled) as? Bool ?? true
            )
        }
    }

    private func observeSettings() {
        observers.append(observe(NotificationCenter.default,
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsDidChange() }
        })
    }

    private func settingsDidChange() {
        let current = SettingsSnapshot.current
        guard current != settingsSnapshot else { return }
        let previous = settingsSnapshot
        settingsSnapshot = current
        if current.defaultTrigger != previous.defaultTrigger || current.isCaseSensitive != previous.isCaseSensitive {
            rebuildIndex()
        }
        if current.isEnabled != previous.isEnabled, current.isEnabled != isEnabled {
            isEnabled = current.isEnabled
        }
    }

    // MARK: - Frontmost app

    private func observeFrontmostApp() {
        observers.append(observe(NSWorkspace.shared.notificationCenter,
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFrontmostApp() }
        })
    }

    private func refreshFrontmostApp() {
        let bundleIdentifier = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        monitor.setFrontmostApp(bundleIdentifier: bundleIdentifier, isExcluded: isExcluded(bundleIdentifier))
    }

    /// Typio never expands inside itself: typing a shortcut into its own
    /// editor must produce the shortcut, not the snippet.
    private func isExcluded(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        if bundleIdentifier == Bundle.main.bundleIdentifier { return !allowsExpansionInTypio }
        return excludedBundleIdentifiers.contains(bundleIdentifier)
    }

    // MARK: - Input source

    private func observeInputSource() {
        observers.append(observe(DistributedNotificationCenter.default(),
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshInputSource() }
        })
    }

    private func refreshInputSource() {
        monitor.setInputMethodComposing(KeyboardInputSource.isComposingInputMethod)
        injector.setPasteKeyCode(KeyboardInputSource.keyCode(for: "v", fallback: CGKeyCode(kVK_ANSI_V)))
    }
}
