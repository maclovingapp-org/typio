import AppKit
import MaclovingKit
import SwiftData
import TypioCore
import SwiftUI
import Testing
@testable import Typio

/// Renders every Settings page, light and dark, to PNG files for visual review.
///
/// Off by default: runs only when `TYPIO_SNAPSHOT_DIR` names an output folder
/// (`TEST_RUNNER_TYPIO_SNAPSHOT_DIR=… xcodebuild test -only-testing:TypioTests/SettingsSnapshotTests`).
/// The window is placed far off screen and never becomes key, so nothing appears on the desktop.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TYPIO_SNAPSHOT_DIR"] != nil))
struct SettingsSnapshotTests {
    @Test func everyPageInBothAppearances() async throws {
        let directory = URL(filePath: ProcessInfo.processInfo.environment["TYPIO_SNAPSHOT_DIR"]!, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let defaults = UserDefaults.standard
        let savedPane = defaults.string(forKey: SettingsKey.settingsPane)
        defer { defaults.set(savedPane, forKey: SettingsKey.settingsPane) }

        let objects = Self.makeObjects()
        let cases: [(name: String, pane: SettingsView.Pane, query: String)] =
            SettingsView.Pane.allCases.map { ($0.rawValue, $0, "") } + [("search-sync", .general, "sync"), ("search-none", .general, "zzz")]
        for appearance in ["light", "dark"] {
            for item in cases {
                defaults.set(item.pane.rawValue, forKey: SettingsKey.settingsPane)
                let view = SettingsView(initialQuery: item.query)
                    .environment(objects.expansion)
                    .environment(objects.coordinator)
                    .environment(objects.folderSync)
                let data = try await Self.render(view, dark: appearance == "dark")
                try data.write(to: directory.appending(path: "settings-\(item.name)-\(appearance).png"))
            }
        }
    }

    /// The shared Macloving About window, as MaclovingKit draws it inside Typio.
    @Test func aboutWindowInBothAppearances() async throws {
        let directory = URL(filePath: ProcessInfo.processInfo.environment["TYPIO_SNAPSHOT_DIR"]!, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let size = NSHostingController(rootView: MaclovingAboutView()).view.fittingSize
        for appearance in ["light", "dark"] {
            let data = try await Self.render(MaclovingAboutView(), dark: appearance == "dark", size: size)
            try data.write(to: directory.appending(path: "about-\(appearance).png"))
        }
    }

    private static func makeObjects() -> (expansion: ExpansionService, coordinator: AppCoordinator, folderSync: FolderSync) {
        let container = TestContainers.make()
        let context = container.mainContext
        let store = SnippetStore(context: context)
        let library = LibraryIndex(context: context)
        let stats = TypingStatsStore(context: context, device: SyncDevice.current.id)
        let expansion = ExpansionService(container: container, stats: stats)
        let folderSync = FolderSync(
            context: context, library: library, defaults: SyncMode.defaults,
            stateDirectory: FileManager.default.temporaryDirectory.appending(path: "TypioSnapshotSync"),
            device: SyncDevice.current, stats: stats, isAvailable: false
        )
        let coordinator = AppCoordinator(
            libraryModel: LibraryModel(store: store, library: library, stats: stats),
            expansion: expansion,
            quickSearch: QuickSearchController(container: container, expansion: expansion, library: library),
            browser: SnippetBrowserController(container: container, expansion: expansion, library: library)
        )
        coordinator.folderSync = folderSync
        return (expansion, coordinator, folderSync)
    }

    /// Draws the whole window, title bar included, without showing it on screen.
    private static func render(_ view: some View, dark: Bool, size: CGSize = SettingsView.size) async throws -> Data {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentViewController = NSHostingController(rootView: view)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(700))
        let frame = try #require(window.contentView?.superview)
        frame.layoutSubtreeIfNeeded()
        let rep = try #require(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
        frame.cacheDisplay(in: frame.bounds, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}

/// Settings search finds the setting people mean, wherever it lives.
@MainActor
struct SettingsSearchTests {
    private func panes(for query: String) -> Set<SettingsView.Pane> {
        Set(SettingsSearchEntry.all.filter { $0.matches(query) }.map(\.pane))
    }

    @Test func findsSettingsByLabelAndByOtherWords() {
        #expect(panes(for: "dropbox") == [.data])
        #expect(panes(for: "Login") == [.general])
        #expect(panes(for: "quick search") == [.shortcuts])
        #expect(panes(for: "space") == [.expansion])
        #expect(panes(for: "dark") == [.general])
    }

    @Test func everyWordMustMatch() {
        #expect(panes(for: "export json").contains(.data))
        #expect(panes(for: "export dropbox").isEmpty)
    }

    @Test func blankOrUnknownQueriesFindNothing() {
        #expect(panes(for: "   ").isEmpty)
        #expect(panes(for: "zzz").isEmpty)
    }

    @Test func everyEntryPointsAtAnAnchorOnItsPage() {
        let pageAnchors: [SettingsView.Pane: Set<SettingsAnchor>] = [
            .general: [.startup, .typing],
            .expansion: [.accessibility, .trigger, .prefix, .excludedApps],
            .shortcuts: [.hotKeys],
            .data: [.sync, .library, .reset],
        ]
        for entry in SettingsSearchEntry.all {
            #expect(pageAnchors[entry.pane]?.contains(entry.anchor) == true, "\(entry.title)")
        }
    }
}
