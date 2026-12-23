import AppKit
import MaclovingOnboarding
import Observation
import SwiftUI

/// App-level behavior that spans scenes: the library window's lifecycle,
/// the Dock icon, global shortcuts and Quick Search.
///
/// Typio is a utility that keeps running without a window. While the
/// library window is open it behaves like a regular app with a Dock icon;
/// once closed it lives in the menu bar only (unless the menu bar icon is
/// hidden, in which case the Dock icon stays so Typio is always reachable).
@MainActor
@Observable
final class AppCoordinator {
    let libraryModel: LibraryModel
    let expansion: ExpansionService
    let hotKeys = GlobalHotKeys()
    let quickSearch: QuickSearchController
    let browser: SnippetBrowserController
    let updater = AppUpdater()

    private(set) var isLibraryWindowVisible = false
    /// Set at launch; the welcome's first-snippet page can join a sync folder.
    @ObservationIgnored var folderSync: FolderSync?
    /// Shows the welcome window. Tests replace it so no window opens.
    @ObservationIgnored var presentOnboarding: (
        _ pages: @escaping () -> [OnboardingPage], _ onFinish: @escaping (OnboardingOutcome) -> Void
    ) -> Void = { pages, onFinish in
        MaclovingOnboarding.show(pages: pages, onFinish: onFinish)
    }

    var transfer: LibraryTransferService { LibraryTransferService(store: libraryModel.store) }

    @ObservationIgnored private var openWindowAction: OpenWindowAction?

    init(libraryModel: LibraryModel, expansion: ExpansionService, quickSearch: QuickSearchController, browser: SnippetBrowserController) {
        self.libraryModel = libraryModel
        self.expansion = expansion
        self.quickSearch = quickSearch
        self.browser = browser

        hotKeys.setHandler(for: .quickSearch) { [weak self] in self?.quickSearch.toggle() }
        hotKeys.setHandler(for: .newSnippet) { [weak self] in self?.newSnippet() }
        hotKeys.setHandler(for: .toggleExpansion) { [weak self] in self?.expansion.isEnabled.toggle() }
        hotKeys.setHandler(for: .browseSnippets) { [weak self] in self?.browser.toggle() }
        quickSearch.onEdit = { [weak self] id in self?.showSnippet(withID: id) }
        browser.onEdit = { [weak self] id in self?.showSnippet(withID: id) }
    }

    func start() {
        #if DEBUG
        // Scripted UI runs must not take over shortcuts on the developer's Mac.
        if UserDefaults.standard.bool(forKey: "TypioDebugAutomation") { return }
        #endif
        hotKeys.reload()
    }

    /// Views that can open windows hand their action over, so AppKit
    /// callbacks (hot keys, the Dock) can open the library too.
    func register(openWindow: OpenWindowAction) {
        openWindowAction = openWindow
    }

    // MARK: - Library window

    #if DEBUG
    /// Opens the library window without activating Typio, for scripted checks.
    func debugOpenLibraryWindow() {
        openWindowAction?(id: TypioApp.libraryWindowID)
    }
    #endif

    func showLibrary() {
        NSApp.setActivationPolicy(.regular)
        if libraryWindow == nil {
            // Brought forward once SwiftUI has created it; see libraryWindowDidAppear.
            wantsLibraryInFront = true
            openWindowAction?(id: TypioApp.libraryWindowID)
        }
        bringLibraryToFront()
        // Menu bar items run while their menu is still closing, and macOS
        // often ignores activation requested then, especially right after
        // Typio stops being a menu-bar-only app. Ask again once it has closed.
        DispatchQueue.main.async { [weak self] in self?.bringLibraryToFront() }
    }

    /// Set while a newly opened library window should come to the front.
    @ObservationIgnored private var wantsLibraryInFront = false

    private func bringLibraryToFront() {
        NSApp.activate()
        guard let window = libraryWindow else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        // Activation is cooperative and can still be declined; this puts the
        // window above other apps' windows regardless, so it never opens behind.
        window.orderFrontRegardless()
    }

    func newSnippet() {
        showLibrary()
        // Let the window come up before focusing its fields.
        Task { @MainActor in libraryModel.newSnippet() }
    }

    func showSnippet(withID id: UUID) {
        showLibrary()
        Task { @MainActor in
            libraryModel.searchText = ""
            libraryModel.sidebarSelection = .all
            libraryModel.snippetSelection = [id]
            libraryModel.editorFocusRequest = .init(snippetID: id, field: .content)
        }
    }

    /// First launch shows the welcome; people who already have snippets
    /// (from an import or an earlier version) skip it.
    func showOnboardingIfNeeded(librarySize: Int) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: SettingsKey.hasCompletedOnboarding) else { return }
        if librarySize > 0 {
            defaults.set(true, forKey: SettingsKey.hasCompletedOnboarding)
        } else {
            showOnboarding()
        }
    }

    /// Opens the welcome, from first launch or Help › Welcome to Typio.
    func showOnboarding() { showOnboarding(includesFirstSnippet: false) }

    /// `includesFirstSnippet` is for scripted checks of a library that has snippets.
    func showOnboarding(includesFirstSnippet: Bool) {
        presentOnboarding({ [unowned self] in
            onboardingPages(folderSync: folderSync, includesFirstSnippet: includesFirstSnippet)
        }, { [weak self] outcome in
            self?.finishOnboarding(showingLibrary: outcome == .completed)
        })
    }

    private func onboardingPages(folderSync: FolderSync?, includesFirstSnippet: Bool = false) -> [OnboardingPage] {
        TypioOnboarding.pages(model: libraryModel, expansion: expansion, folderSync: folderSync, includesFirstSnippet: includesFirstSnippet)
    }

    private func finishOnboarding(showingLibrary: Bool) {
        UserDefaults.standard.set(true, forKey: SettingsKey.hasCompletedOnboarding)
        expansion.allowsExpansionInTypio = false
        if showingLibrary { showLibrary() }
    }

    #if DEBUG
    /// Renders every welcome page, light and dark, for the owner's review.
    func writeOnboardingSnapshots(to directory: URL) {
        _ = try? MaclovingOnboarding.writeSnapshots(to: directory) {
            onboardingPages(folderSync: folderSync, includesFirstSnippet: true)
        }
    }
    #endif

    func exportAll() {
        LibraryTransferPanels.exportLibrary(transfer)
    }

    func exportSelected() {
        let selected = libraryModel.selectedSnippets()
        guard !selected.isEmpty else { return }
        LibraryTransferPanels.exportLibrary(transfer, snippets: selected)
    }

    func importLibrary() {
        LibraryTransferPanels.importLibrary(transfer)
    }

    func reset() {
        guard LibraryTransferPanels.confirmReset(transfer) else { return }
        libraryModel.snippetSelection = []
        libraryModel.sidebarSelection = .all
        hotKeys.reload()
    }

    func libraryWindowDidAppear() {
        isLibraryWindowVisible = true
        NSApp.setActivationPolicy(.regular)
        if wantsLibraryInFront {
            wantsLibraryInFront = false
            bringLibraryToFront()
            DispatchQueue.main.async { [weak self] in self?.bringLibraryToFront() }
        }
    }

    func libraryWindowDidDisappear() {
        isLibraryWindowVisible = false
        updateActivationPolicy()
    }

    /// Without a window, Typio leaves the Dock and lives in the menu bar,
    /// unless the menu bar icon is hidden.
    func updateActivationPolicy() {
        guard !isLibraryWindowVisible else { return }
        let showsMenuBarIcon = UserDefaults.standard.object(forKey: SettingsKey.showMenuBarIcon) as? Bool ?? true
        NSApp.setActivationPolicy(showsMenuBarIcon ? .accessory : .regular)
    }

    /// At login, Typio starts quietly in the menu bar unless asked otherwise.
    func applyLaunchBehavior() {
        let opensWindow = UserDefaults.standard.bool(forKey: SettingsKey.openWindowAtLogin)
        guard LaunchAtLogin.isLaunchingAtLogin, !opensWindow else { return }
        quietLaunchDate = .now
        Task { @MainActor in
            libraryWindow?.close()
            updateActivationPolicy()
        }
    }

    /// When Typio last started quietly at login.
    @ObservationIgnored private var quietLaunchDate: Date?

    /// How long after a quiet start a reopen request is taken to be part of logging in.
    static let quietLaunchReopenGrace: TimeInterval = 20

    /// Whether a reopen request should show the library. Right after a quiet start
    /// at login, it shouldn't: a second login item for the same app (such as one left
    /// from before the bundle ID changed) reaches the running app as a reopen.
    func shouldShowLibraryOnReopen(now: Date = .now) -> Bool {
        guard let quietLaunchDate else { return true }
        return now.timeIntervalSince(quietLaunchDate) >= Self.quietLaunchReopenGrace
    }

    private var libraryWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(TypioApp.libraryWindowID) == true && $0.canBecomeMain }
    }
}

/// Keeps Typio running without windows and reopens the library from the Dock.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var coordinator: AppCoordinator?

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard TypioModelContainer.isLaunchCheck else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        print("Typio \(version) launched")
        exit(0)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator?.applyLaunchBehavior()
        // Tools/release.sh asks the installed copy to quit before replacing it.
        // Quitting normally saves any snippet still being edited.
        DistributedNotificationCenter.default().addObserver(
            forName: Self.quitForUpdateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { NSApp.terminate(nil) }
        }
    }

    static let quitForUpdateNotification = Notification.Name("app.typio.Typio.quitForUpdate")

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows, coordinator?.shouldShowLibraryOnReopen() == true { coordinator?.showLibrary() }
        return true
    }
}
