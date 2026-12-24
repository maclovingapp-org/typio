import SwiftData
import SwiftUI
import TypioCore

@main
struct TypioApp: App {
    static let libraryWindowID = "library"

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(SettingsKey.showMenuBarIcon) private var showsMenuBarIcon = true

    private let container: ModelContainer
    private let storeFailure: Error?
    @State private var libraryModel: LibraryModel
    @State private var expansion: ExpansionService
    @State private var folderSync: FolderSync
    @State private var coordinator: AppCoordinator

    init() {
        #if DEBUG
        CloudKitSchemaSetup.runIfRequested()
        #endif
        LegacyDefaults.migrateIfNeeded()
        let launch = TypioModelContainer.makeForLaunch()
        container = launch.container
        storeFailure = launch.failure

        let store = SnippetStore(context: launch.container.mainContext)
        if !TypioModelContainer.isRunningTests { store.discardBlankSnippets() }
        // One index of the library, shared by the window and Quick Search.
        let library = LibraryIndex(context: launch.container.mainContext)
        let stats = TypingStatsStore(context: launch.container.mainContext, device: SyncDevice.current.id)
        let libraryModel = LibraryModel(store: store, library: library, stats: stats)
        let expansion = ExpansionService(container: launch.container, stats: stats)
        let folderSync = FolderSync(
            context: launch.container.mainContext,
            library: library,
            defaults: SyncMode.defaults,
            stateDirectory: TypioModelContainer.storeURL.deletingLastPathComponent().appending(path: "Sync", directoryHint: .isDirectory),
            device: SyncDevice.current,
            stats: stats,
            // Never with the empty stand-in library: sync would take every snippet
            // for deleted and delete them on the other Macs too.
            isAvailable: launch.failure == nil && !TypioModelContainer.isRunningTests && (!TypioModelContainer.usesSampleData || Self.allowsSampleSync)
        )
        let coordinator = AppCoordinator(
            libraryModel: libraryModel,
            expansion: expansion,
            quickSearch: QuickSearchController(container: launch.container, expansion: expansion, library: library),
            browser: SnippetBrowserController(container: launch.container, expansion: expansion, library: library)
        )
        coordinator.folderSync = folderSync
        if !TypioModelContainer.isRunningTests {
            coordinator.start()
            // Not needed to draw the first window: building the shortcut index
            // and installing the keyboard tap wait one run loop turn.
            Task { @MainActor in expansion.start() }
            folderSync.onSettingsApplied = { [weak coordinator] in coordinator?.hotKeys.reload() }
            // Not while the library failed to open: the real use counts aren't here.
            if launch.failure == nil { Task { @MainActor in stats.seedFromPastUse() } }
            if SyncMode.current == .folder, folderSync.isAvailable {
                Task { @MainActor in await folderSync.resume() }
            }
        }
        _libraryModel = State(initialValue: libraryModel)
        _expansion = State(initialValue: expansion)
        _folderSync = State(initialValue: folderSync)
        _coordinator = State(initialValue: coordinator)

        #if DEBUG
        DebugAutomation.model = libraryModel
        DebugAutomation.coordinator = coordinator
        DebugAutomation.folderSync = folderSync
        DebugAutomation.startIfRequested()
        #endif
    }

    /// Debug only: lets a sample-data session sync, for scripted checks with
    /// a throwaway folder (`-TypioAllowSampleSync YES`). Never the real one.
    private static var allowsSampleSync: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "TypioAllowSampleSync")
        #else
        false
        #endif
    }

    var body: some Scene {
        Window("Typio", id: Self.libraryWindowID) {
            LibraryView(model: libraryModel)
                .environment(expansion)
                .environment(coordinator)
                .environment(folderSync)
                .appliesAppearancePreference()
                .modifier(StoreFailureAlert(failure: storeFailure))
                .onAppear { appDelegate.coordinator = coordinator }
        }
        .modelContainer(container)
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: Layout.Window.defaultWidth, height: Layout.Window.defaultHeight)
        // Unit tests run inside the app and must not open windows.
        .defaultLaunchBehavior(TypioModelContainer.isRunningTests ? .suppressed : .automatic)
        .commands {
            TypioCommands(model: libraryModel, coordinator: coordinator)
        }

        MenuBarExtra(isInserted: TypioModelContainer.isRunningTests ? .constant(false) : $showsMenuBarIcon) {
            MenuBarContent(coordinator: coordinator, expansion: expansion)
                .modelContainer(container)
        } label: {
            MenuBarLabel(coordinator: coordinator, expansion: expansion)
                .onAppear { appDelegate.coordinator = coordinator }
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environment(expansion)
                .environment(coordinator)
                .environment(folderSync)
                .appliesAppearancePreference()
        }
        .modelContainer(container)
    }
}

/// Explains, once, that the library couldn't be opened and changes won't persist.
private struct StoreFailureAlert: ViewModifier {
    let failure: Error?
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .onAppear { isPresented = failure != nil }
            .alert("Typio couldn’t open your snippet library", isPresented: $isPresented) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("You can keep working, but changes made now won’t be saved. Quit and reopen Typio to try again.")
            }
    }
}
