import AppKit
import MaclovingOnboarding
import SwiftUI
import TypioCore

/// Typio's first-run welcome, built on the shared Macloving template: what
/// Typio does, its one permission, a first snippet (or the snippets from
/// another Mac), and where to find things afterwards.
@MainActor
enum TypioOnboarding {
    /// `includesFirstSnippet` forces the first-snippet page, for screenshot
    /// reviews; normally it shows only to people with no snippets yet.
    @OnboardingBuilder
    static func pages(
        model: LibraryModel, expansion: ExpansionService, folderSync: FolderSync?, includesFirstSnippet: Bool = false
    ) -> [OnboardingPage] {
        OnboardingPage.welcome(
            title: String(localized: "Welcome to Typio"),
            message: String(localized: "Type a short shortcut and Typio replaces it with the full text, in any app."),
            items: [
                OnboardingItem(
                    symbol: "macwindow",
                    title: String(localized: "Works wherever you type"),
                    detail: String(localized: "Mail, Messages, your browser, your code editor.")
                ),
                OnboardingItem(
                    symbol: "keyboard",
                    title: String(localized: "Shortcuts you choose"),
                    detail: exampleSentence
                ),
                OnboardingItem(
                    symbol: "arrow.triangle.2.circlepath",
                    title: String(localized: "On all your Macs"),
                    detail: String(localized: "Sync your snippets through Dropbox, Google Drive or iCloud.")
                ),
            ]
        )
        OnboardingPage.permission(.accessibility(
            reason: String(localized: "Typio needs Accessibility to replace a shortcut with its text in other apps. It looks only at the last few characters you type, never at password fields, and stores nothing.")
        ))
        if includesFirstSnippet || !model.library.records.contains(where: { !$0.isInTrash }) {
            OnboardingPage.custom(
                id: "first-snippet",
                title: String(localized: "Make your first snippet"),
                message: String(localized: "Give it a shortcut and the text it stands for, then try it right here."),
                symbol: OnboardingSymbol("text.badge.plus")
            ) {
                FirstSnippetPage(model: model, folderSync: folderSync)
                    .environment(expansion)
            }
        }
        OnboardingPage.done(
            title: String(localized: "You’re ready"),
            message: String(localized: "Here’s where to find things from now on."),
            items: doneItems,
            finishTitle: String(localized: "Open Typio")
        )
    }

    /// "Type ;addr and press Space to get your full address.", following the
    /// chosen prefix and trigger.
    private static var exampleSentence: String {
        let shortcut = ShortcutPrefix.example("addr", prefix: UserDefaults.standard.string(forKey: SettingsKey.shortcutPrefix) ?? ShortcutPrefix.default)
        return switch currentTrigger {
        case .immediate: String(localized: "Type \(shortcut) to get your full address.")
        case .space: String(localized: "Type \(shortcut) and press Space to get your full address.")
        case .return: String(localized: "Type \(shortcut) and press Return to get your full address.")
        case .tab: String(localized: "Type \(shortcut) and press Tab to get your full address.")
        case .punctuation: String(localized: "Type \(shortcut) and a period or comma to get your full address.")
        }
    }

    static var currentTrigger: ExpansionTrigger {
        UserDefaults.standard.string(forKey: SettingsKey.defaultTrigger).flatMap(ExpansionTrigger.init) ?? .default
    }

    private static var doneItems: [OnboardingItem] {
        var items = [OnboardingItem(
            symbol: "menubar.rectangle",
            title: String(localized: "Typio is in the menu bar"),
            detail: String(localized: "It keeps working with every window closed. Open your snippets or pause expansion from its icon.")
        )]
        if let quickSearch = HotKeyAction.quickSearch.hotKey {
            items.append(OnboardingItem(
                symbol: "magnifyingglass",
                title: String(localized: "Find any snippet with \(quickSearch.displayString)"),
                detail: String(localized: "Quick Search pastes a snippet when you don’t remember its shortcut.")
            ))
        }
        items.append(OnboardingItem(
            symbol: "gearshape",
            title: String(localized: "Make it yours"),
            detail: String(localized: "Choose when snippets expand, and set up sync, in Typio Settings.")
        ))
        return items
    }
}

/// The first-snippet page: a three-field form, a place to try the snippet,
/// and, for a second Mac, a way to bring snippets over instead.
private struct FirstSnippetPage: View {
    let model: LibraryModel
    /// Nil when there's nothing to sync with (tests).
    let folderSync: FolderSync?

    @Environment(ExpansionService.self) private var expansion
    @State private var name = String(localized: "Address")
    @State private var shortcut = ShortcutPrefix.example("addr", prefix: UserDefaults.standard.string(forKey: SettingsKey.shortcutPrefix) ?? ShortcutPrefix.default)
    @State private var content = String(localized: "12 Market Street, Springfield")
    @State private var createdID: UUID?
    @State private var tryText = ""
    @State private var existingSync: CloudFolderProvider.Account?
    @State private var isUnlocking = false
    @FocusState private var isTryFieldFocused: Bool

    private var hasWorked: Bool { !content.isEmpty && tryText.contains(content) }
    private var canCreate: Bool { !shortcut.trimmingCharacters(in: .whitespaces).isEmpty && !content.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xLarge) {
            form
            if createdID != nil {
                tryArea
            } else if let folderSync, folderSync.isAvailable {
                syncRow(folderSync)
            }
        }
        .onDisappear { expansion.allowsExpansionInTypio = false }
        .task { existingSync = await CloudFolderProvider.existingTypioSync() }
        .sheet(isPresented: $isUnlocking) {
            PassphraseSheet(purpose: .unlock) { isUnlocking = false }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: Spacing.large) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.large, verticalSpacing: Spacing.medium) {
                GridRow {
                    Text("Name").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    TextField("Name", text: $name)
                }
                GridRow {
                    Text("Shortcut").foregroundStyle(.secondary)
                    TextField("Shortcut", text: $shortcut)
                        .font(Typography.fieldShortcut)
                        .autocorrectionDisabled()
                }
                GridRow(alignment: .top) {
                    Text("Text").foregroundStyle(.secondary)
                    TextField("Text", text: $content, axis: .vertical)
                        .lineLimit(1...3)
                }
            }
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .disabled(createdID != nil)
            .onSubmit { if createdID == nil, canCreate { create() } }

            HStack {
                Spacer()
                if createdID == nil {
                    Button("Create Snippet", action: create)
                        .disabled(!canCreate)
                } else {
                    Label("Snippet created", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(StatusColor.success)
                }
            }
            .frame(minHeight: 22)
        }
    }

    private var tryArea: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            Text(tryInstruction).font(.callout).foregroundStyle(.secondary)
            TextField("Try it here", text: $tryText)
                .textFieldStyle(.roundedBorder)
                .focused($isTryFieldFocused)
            Group {
                if hasWorked {
                    Label("It works. Your shortcut expands in every app.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(StatusColor.success)
                } else if !expansion.permission.isGranted {
                    Label("Shortcuts expand once Typio has Accessibility access.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
        }
    }

    /// For a second Mac: bring the snippets over instead of starting fresh.
    private func syncRow(_ folderSync: FolderSync) -> some View {
        HStack(spacing: Spacing.medium) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            if let folder = folderSync.folder {
                VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                    SyncStatusLabel(status: folderSync.status).labelStyle(.titleOnly)
                    Text(CloudFolderProvider.displayPath(for: folder))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.callout)
                Spacer()
                if folderSync.status == .needsPassphrase {
                    Button("Enter Passphrase…") { isUnlocking = true }
                }
            } else {
                Text("Already use Typio on another Mac?").font(.callout)
                Spacer()
                if let existingSync {
                    Button("Sync Through \(existingSync.title)") { connect(folderSync, to: existingSync.typioFolder) }
                } else {
                    Button("Choose Sync Folder…") {
                        if let url = FolderSync.chooseFolder() { connect(folderSync, to: url) }
                    }
                }
            }
        }
        .controlSize(.regular)
        .padding(.horizontal, Spacing.large)
        .padding(.vertical, Spacing.medium)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var tryInstruction: String {
        switch TypioOnboarding.currentTrigger {
        case .immediate: String(localized: "Type \(shortcut) below.")
        case .space: String(localized: "Type \(shortcut) below, then press Space.")
        case .return: String(localized: "Type \(shortcut) below, then press Return.")
        case .tab: String(localized: "Type \(shortcut) below, then press Tab.")
        case .punctuation: String(localized: "Type \(shortcut) below, then a period or comma.")
        }
    }

    private func connect(_ folderSync: FolderSync, to url: URL) {
        SyncMode.current = .folder
        Task { await folderSync.connect(to: url) }
    }

    private func create() {
        guard canCreate else { return }
        let snippet = model.store.createSnippet(in: nil)
        snippet.name = name.trimmingCharacters(in: .whitespaces)
        snippet.shortcut = shortcut.trimmingCharacters(in: .whitespaces)
        snippet.content = content
        model.store.save()
        createdID = snippet.id
        expansion.allowsExpansionInTypio = true
        isTryFieldFocused = true
    }
}
