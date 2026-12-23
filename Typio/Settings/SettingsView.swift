import CloudKit
import SwiftUI
import TypioCore

/// Typio's Settings window: a persistent category sidebar with search on the left,
/// the chosen page's grouped controls on the right. Reopens on the page you used last.
///
/// The window keeps one size for every page, so switching pages never makes it jump;
/// long pages scroll.
struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general
        case expansion
        case shortcuts
        case data

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .general: "General"
            case .expansion: "Expansion"
            case .shortcuts: "Shortcuts"
            case .data: "Sync & Data"
            }
        }

        var systemImage: String {
            switch self {
            case .general: "gearshape"
            case .expansion: "text.cursor"
            case .shortcuts: "command"
            case .data: "arrow.triangle.2.circlepath"
            }
        }
    }

    static let size = CGSize(width: 720, height: 560)
    static let sidebarWidth: CGFloat = 200

    @AppStorage(SettingsKey.settingsPane) private var pane = Pane.general
    @State private var query: String
    /// The section a search result asked to show; cleared once scrolled to.
    @State private var requestedAnchor: SettingsAnchor?

    /// `initialQuery` opens with a search already typed (used for snapshots).
    init(initialQuery: String = "") {
        _query = State(initialValue: initialQuery)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            SettingsSidebar(pane: $pane, query: $query) { entry in
                pane = entry.pane
                requestedAnchor = entry.anchor
            }
            .frame(width: Self.sidebarWidth)
            .navigationSplitViewColumnWidth(min: Self.sidebarWidth, ideal: Self.sidebarWidth, max: Self.sidebarWidth)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            ScrollViewReader { proxy in
                SettingsPage(pane: pane)
                    .onChange(of: requestedAnchor, initial: true) { _, anchor in
                        guard let anchor else { return }
                        withAnimation(.snappy) { proxy.scrollTo(anchor, anchor: .top) }
                        requestedAnchor = nil
                    }
            }
            .navigationTitle(pane.title)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// One page's grouped form.
private struct SettingsPage: View {
    let pane: SettingsView.Pane

    var body: some View {
        switch pane {
        case .general: GeneralSettingsPane()
        case .expansion: ExpansionSettingsPane()
        case .shortcuts: ShortcutsSettingsPane()
        case .data: DataSettingsPane()
        }
    }
}

/// The sections a search result can scroll to.
enum SettingsAnchor: String, Hashable {
    case startup, typing, accessibility, trigger, prefix, excludedApps, hotKeys, sync, library, reset
}

/// A setting that search can find: its label, where it lives, and other words people might use.
struct SettingsSearchEntry: Identifiable, Hashable {
    let title: String
    let pane: SettingsView.Pane
    let anchor: SettingsAnchor
    let keywords: [String]

    var id: String { "\(pane.rawValue).\(title)" }

    func matches(_ query: String) -> Bool {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return false }
        let haystack = ([title] + keywords).joined(separator: " ").lowercased()
        return words.allSatisfy { haystack.contains($0) }
    }

    static var all: [SettingsSearchEntry] {
        func entry(_ title: String.LocalizationValue, _ pane: SettingsView.Pane, _ anchor: SettingsAnchor, _ keywords: [String]) -> SettingsSearchEntry {
            SettingsSearchEntry(title: String(localized: title), pane: pane, anchor: anchor, keywords: keywords)
        }
        return [
            entry("Launch Typio at login", .general, .startup, ["login", "startup", "start", "open"]),
            entry("Open the library window at login", .general, .startup, ["login", "window", "library"]),
            entry("Show Typio in the menu bar", .general, .startup, ["menu bar", "dock", "icon", "status"]),
            entry("Expand shortcuts as you type", .general, .typing, ["pause", "resume", "on", "off", "enable"]),
            entry("Appearance", .general, .typing, ["dark", "light", "theme", "mode"]),
            entry("Accessibility access", .expansion, .accessibility, ["permission", "privacy", "allow"]),
            entry("Expand snippets", .expansion, .trigger, ["trigger", "space", "tab", "return", "immediately", "punctuation"]),
            entry("Match shortcut capitalization", .expansion, .trigger, ["case", "capital", "uppercase"]),
            entry("Sound after expanding", .expansion, .trigger, ["sound", "audio", "feedback"]),
            entry("Start new shortcuts with", .expansion, .prefix, ["prefix", "semicolon"]),
            entry("Excluded Apps", .expansion, .excludedApps, ["exclude", "ignore", "apps", "never"]),
        ] + HotKeyAction.allCases.map {
            SettingsSearchEntry(title: $0.title, pane: .shortcuts, anchor: .hotKeys, keywords: ["shortcut", "hot key", "keyboard", "global"])
        } + [
            entry("Sync between Macs", .data, .sync, ["sync", "icloud", "dropbox", "google drive", "folder", "passphrase", "snapshot", "restore"]),
            entry("Export All", .data, .library, ["export", "backup", "back up", "json"]),
            entry("Import", .data, .library, ["import", "add", "json"]),
            entry("Library file", .data, .library, ["finder", "file", "store", "location"]),
            entry("Reset Typio", .data, .reset, ["reset", "erase", "empty", "start over"]),
        ]
    }
}

/// Categories, or search results while there's a query. Rows share the library
/// sidebar's compact row component.
private struct SettingsSidebar: View {
    @Binding var pane: SettingsView.Pane
    @Binding var query: String
    let reveal: (SettingsSearchEntry) -> Void

    private var results: [SettingsSearchEntry] {
        SettingsSearchEntry.all.filter { $0.matches(query) }
    }

    var body: some View {
        let isSearching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        List(selection: isSearching ? .constant(nil) : Binding($pane)) {
            if isSearching {
                ForEach(results) { result in
                    Button { reveal(result) } label: {
                        SidebarLabel(title: LocalizedStringKey(result.title), systemImage: result.pane.systemImage)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(Text(result.pane.title))
                }
            } else {
                ForEach(SettingsView.Pane.allCases) { category in
                    SidebarLabel(title: category.title, systemImage: category.systemImage)
                        .tag(category)
                }
            }
        }
        .listStyle(.sidebar)
        .environment(\.sidebarRowSize, .small)
        .searchable(text: $query, placement: .sidebar, prompt: "Search")
        .overlay {
            if isSearching && results.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
    }
}

private extension Binding where Value == SettingsView.Pane? {
    /// Lets a List take a non-optional page as its selection; deselecting keeps the current page.
    init(_ pane: Binding<SettingsView.Pane>) {
        self.init(get: { pane.wrappedValue }, set: { if let new = $0 { pane.wrappedValue = new } })
    }
}

// MARK: - General

private struct GeneralSettingsPane: View {
    @Environment(ExpansionService.self) private var expansion
    @Environment(AppCoordinator.self) private var coordinator
    @AppStorage(SettingsKey.appearance) private var appearance = AppearancePreference.system
    @AppStorage(SettingsKey.showMenuBarIcon) private var showsMenuBarIcon = true
    @AppStorage(SettingsKey.openWindowAtLogin) private var opensWindowAtLogin = false
    @State private var launchesAtLogin = LaunchAtLogin.isEnabled
    @State private var needsLoginApproval = LaunchAtLogin.needsApproval

    var body: some View {
        @Bindable var expansion = expansion
        Form {
            Section {
                Toggle("Launch Typio at login", isOn: $launchesAtLogin)
                    .onChange(of: launchesAtLogin) { _, enabled in
                        guard enabled != (LaunchAtLogin.isEnabled || LaunchAtLogin.needsApproval) else { return }
                        LaunchAtLogin.setEnabled(enabled)
                        launchesAtLogin = LaunchAtLogin.isEnabled || LaunchAtLogin.needsApproval
                        needsLoginApproval = LaunchAtLogin.needsApproval
                    }
                if needsLoginApproval {
                    LabeledContent("Waiting for your approval") {
                        Button("Open Login Items…", action: LaunchAtLogin.openLoginItemsSettings)
                    }
                }
                Toggle("Open the library window at login", isOn: $opensWindowAtLogin)
                    .disabled(!launchesAtLogin)
                Toggle("Show Typio in the menu bar", isOn: $showsMenuBarIcon)
                    .onChange(of: showsMenuBarIcon) { coordinator.updateActivationPolicy() }
            } footer: {
                if !showsMenuBarIcon {
                    Text("Typio stays in the Dock so you can always reach it.")
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                }
            }
            .id(SettingsAnchor.startup)

            Section {
                Toggle("Expand shortcuts as you type", isOn: $expansion.isEnabled)
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppearancePreference.allCases) { preference in
                        Text(preference.title).tag(preference)
                    }
                }
            }
            .id(SettingsAnchor.typing)
        }
        .formStyle(.grouped)
        .onAppear {
            launchesAtLogin = LaunchAtLogin.isEnabled || LaunchAtLogin.needsApproval
            needsLoginApproval = LaunchAtLogin.needsApproval
        }
    }
}

// MARK: - Expansion

private struct ExpansionSettingsPane: View {
    @Environment(ExpansionService.self) private var expansion
    @AppStorage(SettingsKey.defaultTrigger) private var defaultTrigger = ExpansionTrigger.default
    @AppStorage(SettingsKey.caseSensitiveShortcuts) private var caseSensitive = true
    @AppStorage(SettingsKey.shortcutPrefix) private var shortcutPrefix = ShortcutPrefix.default
    @AppStorage(SettingsKey.expansionSound) private var expansionSound = ExpansionSound.defaultChoice

    var body: some View {
        Form {
            Section {
                AccessibilityStatusRow(permission: expansion.permission)
            } footer: {
                Text("Typio only looks at the last few characters you type, just enough to spot a shortcut. Nothing you type is stored, and password fields are never watched.")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }
            .id(SettingsAnchor.accessibility)

            Section {
                Picker("Expand snippets", selection: $defaultTrigger) {
                    ForEach(ExpansionTrigger.allCases, id: \.self) { trigger in
                        Text(trigger.title).tag(trigger)
                    }
                }
                Toggle("Match shortcut capitalization", isOn: $caseSensitive)
                Picker("Sound after expanding", selection: $expansionSound) {
                    ForEach(ExpansionSound.choices, id: \.self) { name in
                        Text(name == ExpansionSound.defaultChoice ? String(localized: "\(name) (Default)") : name).tag(name)
                    }
                    Divider()
                    Text("None").tag(ExpansionSound.none)
                }
                .onChange(of: expansionSound) { _, name in ExpansionSound.preview(name) }
            } footer: {
                Text(defaultTrigger.explanation + " " + String(localized: "Individual snippets can override this."))
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }
            .id(SettingsAnchor.trigger)

            Section {
                Picker("Start new shortcuts with", selection: $shortcutPrefix) {
                    ForEach(ShortcutPrefixOption.all, id: \.value) { option in
                        Text(option.title).tag(option.value)
                    }
                }
            } footer: {
                Text(shortcutPrefix.isEmpty
                     ? String(localized: "The shortcut field starts empty.")
                     : String(localized: "Clicking into an empty shortcut field fills in \(shortcutPrefix) for you. Existing shortcuts don’t change."))
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }
            .id(SettingsAnchor.prefix)

            Section("Excluded Apps") {
                ExcludedAppsList()
            }
            .id(SettingsAnchor.excludedApps)
        }
        .formStyle(.grouped)
    }
}

/// Prefixes worth offering: easy to type, and rare at the start of a word.
private struct ShortcutPrefixOption {
    let value: String
    let title: String

    static let all: [ShortcutPrefixOption] = [";", "/", ",", ".", "\\", "!", "@", "#", "=", "~"]
        .map { ShortcutPrefixOption(value: $0, title: $0 == ";" ? String(localized: "; (Default)") : $0) }
        + [ShortcutPrefixOption(value: "", title: String(localized: "Nothing"))]
}

private struct AccessibilityStatusRow: View {
    let permission: AccessibilityPermission
    @State private var isShowingGuide = false

    var body: some View {
        LabeledContent("Accessibility access") {
            HStack {
                if permission.isGranted {
                    Label("Allowed", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(StatusColor.success)
                        .labelStyle(.titleAndIcon)
                } else {
                    Button("Open System Settings…", action: permission.openSystemSettings)
                }
                Button("Help", systemImage: "questionmark.circle") { isShowingGuide = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("How to allow Accessibility, and what to do if shortcuts don’t expand")
            }
        }
        .sheet(isPresented: $isShowingGuide) {
            VStack(alignment: .leading, spacing: Spacing.xLarge) {
                Text("Allow Accessibility").font(.title3.weight(.semibold))
                PermissionStepsView(permission: permission)
                PermissionTroubleshooting()
                HStack {
                    Spacer()
                    if !permission.isGranted {
                        Button("Open System Settings", action: permission.openSystemSettings)
                    }
                    Button("Done") { isShowingGuide = false }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(Spacing.xxLarge)
            .frame(width: 600)
        }
    }
}

// MARK: - Shortcuts

private struct ShortcutsSettingsPane: View {
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        Form {
            Section {
                ForEach(HotKeyAction.allCases) { action in
                    LabeledContent(action.title) {
                        VStack(alignment: .trailing, spacing: Spacing.xxSmall) {
                            HotKeyRecorder(action: action, hotKeys: coordinator.hotKeys)
                            if coordinator.hotKeys.conflicts.contains(action) {
                                Text("Already used by macOS or another app")
                                    .font(Typography.message)
                                    .foregroundStyle(StatusColor.critical)
                            }
                        }
                    }
                }
            } footer: {
                Text("These shortcuts work in any app. Click one to change it; press Delete while recording to remove it.")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }
            .id(SettingsAnchor.hotKeys)
        }
        .formStyle(.grouped)
    }
}

// MARK: - Data

private struct DataSettingsPane: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(FolderSync.self) private var folderSync

    private var storageDescription: String {
        if CloudSync.isActive {
            return String(localized: "Your snippets are stored on this Mac and in your private iCloud. Exports are plain JSON files you can keep anywhere.")
        }
        if folderSync.folder != nil {
            return String(localized: "Your snippets are stored on this Mac and in the sync folder. Exports are plain JSON files you can keep anywhere.")
        }
        return String(localized: "Your snippets are stored only on this Mac. Exports are plain JSON files you can keep anywhere.")
    }

    var body: some View {
        Form {
            SyncSettingsSection()
                .id(SettingsAnchor.sync)

            Section {
                LabeledContent("Back up your snippets") {
                    Button("Export All…", action: coordinator.exportAll)
                }
                LabeledContent("Add snippets from an export") {
                    Button("Import…", action: coordinator.importLibrary)
                }
                LabeledContent("Library file") {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([TypioModelContainer.storeURL])
                    }
                }
            } footer: {
                Text(storageDescription)
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }
            .id(SettingsAnchor.library)

            Section {
                LabeledContent("Start over with an empty library") {
                    Button("Reset Typio…", role: .destructive, action: coordinator.reset)
                }
            }
            .id(SettingsAnchor.reset)
        }
        .formStyle(.grouped)
    }
}
