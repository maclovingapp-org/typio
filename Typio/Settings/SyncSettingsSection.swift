import AppKit
import CloudKit
import SwiftUI
import TypioCore

/// What the Sync menu offers. Dropbox and Google Drive are folder sync with
/// the folder found for you; Other Folder is any folder you pick.
enum SyncChoice: Hashable {
    case off, dropbox, googleDrive, iCloud, otherFolder

    init(mode: SyncMode, folder: URL?) {
        switch mode {
        case .off: self = .off
        case .iCloud: self = .iCloud
        case .folder:
            switch folder.flatMap({ CloudFolderProvider.provider(for: $0) }) {
            case .dropbox: self = .dropbox
            case .googleDrive: self = .googleDrive
            case nil: self = .otherFolder
            }
        }
    }

    var provider: CloudFolderProvider? {
        switch self {
        case .dropbox: .dropbox
        case .googleDrive: .googleDrive
        default: nil
        }
    }
}

/// Settings → Data → Sync: off, Dropbox, Google Drive, iCloud, or any folder
/// another app keeps in sync.
struct SyncSettingsSection: View {
    @Environment(FolderSync.self) private var folderSync
    @Environment(\.openURL) private var openURL
    @State private var mode = SyncMode.current
    /// Shown in the menu while Typio looks for Dropbox or Google Drive.
    @State private var pendingChoice: SyncChoice?
    @State private var missingProvider: CloudFolderProvider?
    @State private var accountChoices: [CloudFolderProvider.Account] = []
    @State private var connectError: String?
    @State private var isShowingHelp = false
    @State private var accountStatus: CKAccountStatus?
    @State private var sheet: SheetKind?

    enum SheetKind: Identifiable {
        case setPassphrase, unlock, snapshots
        var id: Self { self }
    }

    private var choice: SyncChoice {
        pendingChoice ?? SyncChoice(mode: mode, folder: folderSync.folder)
    }

    var body: some View {
        Section {
            Picker("Sync between Macs", selection: Binding(get: { choice }, set: choose)) {
                Text("Off").tag(SyncChoice.off)
                Text("Dropbox").tag(SyncChoice.dropbox)
                Text("Google Drive").tag(SyncChoice.googleDrive)
                Text("iCloud").tag(SyncChoice.iCloud)
                    .selectionDisabled(!CloudSync.isSupportedByBuild)
                Text("Other Folder…").tag(SyncChoice.otherFolder)
            }
            .disabled(pendingChoice != nil)

            if pendingChoice != nil {
                LabeledContent("Folder") {
                    HStack(spacing: Spacing.medium) {
                        ProgressView().controlSize(.small)
                        Text("Looking for \(pendingChoice?.provider?.name ?? "")…").foregroundStyle(.secondary)
                    }
                }
            } else if mode == .folder {
                folderRows
            }
            if (mode == .iCloud) != CloudSync.isActive, CloudSync.isSupportedByBuild {
                LabeledContent(mode == .iCloud ? "iCloud sync starts after Typio relaunches" : "iCloud sync stops after Typio relaunches") {
                    Button("Relaunch Typio", action: CloudSync.relaunch)
                }
            }
        } header: {
            Text("Sync")
        } footer: {
            Text(footer)
                .foregroundStyle(.secondary)
                .font(.subheadline)
        }
        .sheet(item: $sheet) { kind in
            switch kind {
            case .setPassphrase: PassphraseSheet(purpose: .protect) { sheet = nil }
            case .unlock: PassphraseSheet(purpose: .unlock) { sheet = nil }
            case .snapshots: SnapshotsSheet { sheet = nil }
            }
        }
        .alert(
            "\(missingProvider?.name ?? "") isn’t set up on this Mac",
            isPresented: Binding(get: { missingProvider != nil }, set: { if !$0 { missingProvider = nil } }),
            presenting: missingProvider
        ) { provider in
            Button("Download \(provider.name)") { openURL(provider.downloadURL) }
            Button("Choose Folder…") { chooseFolder() }
            Button("Cancel", role: .cancel) {}
        } message: { provider in
            Text("Install \(provider.name) and sign in, then choose \(provider.name) here again. You can also choose a folder yourself.")
        }
        .confirmationDialog(
            "Which \(accountChoices.first?.provider.name ?? "") account?",
            isPresented: Binding(get: { !accountChoices.isEmpty }, set: { if !$0 { accountChoices = [] } })
        ) {
            ForEach(accountChoices) { account in
                Button(account.label ?? account.provider.name) { Task { await connect(to: account) } }
            }
            Button("Cancel", role: .cancel) { pendingChoice = nil }
        } message: {
            Text("Choose the same account on each of your Macs.")
        }
        .alert(
            "Couldn’t start syncing",
            isPresented: Binding(get: { connectError != nil }, set: { if !$0 { connectError = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(connectError ?? "")
        }
        .task {
            if CloudSync.isActive { accountStatus = await CloudSync.accountStatus() }
        }
    }

    @ViewBuilder
    private var folderRows: some View {
        LabeledContent("Folder") {
            HStack {
                if let folder = folderSync.folder {
                    Text(CloudFolderProvider.displayPath(for: folder))
                        .lineLimit(1)
                        .truncationMode(.head)
                        .foregroundStyle(.secondary)
                        .help(folder.path(percentEncoded: false))
                }
                Button(folderSync.folder == nil ? "Choose…" : "Change…") { chooseFolder() }
                    .disabled(!folderSync.isAvailable)
                Button("How Folder Sync Works", systemImage: "questionmark.circle") { isShowingHelp.toggle() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("How to set up sync on each Mac, and what to do if a Mac doesn’t appear")
                    .popover(isPresented: $isShowingHelp, arrowEdge: .trailing) {
                        FolderSyncHelp(provider: choice.provider, folder: folderSync.folder)
                    }
                    #if DEBUG
                    .onReceive(NotificationCenter.default.publisher(for: .typioDebugSyncHelp)) { _ in isShowingHelp = true }
                    #endif
            }
        }
        if folderSync.folder != nil {
            LabeledContent {
                HStack {
                    if folderSync.status == .needsPassphrase {
                        Button("Enter Passphrase…") { sheet = .unlock }
                    } else {
                        Button("Sync Now") { Task { await folderSync.syncNow() } }
                            .disabled(folderSync.status == .syncing)
                    }
                }
            } label: {
                SyncStatusLabel(status: folderSync.status)
            }
            if !folderSync.otherMacs.isEmpty {
                LabeledContent("Also syncing") {
                    Text(otherMacsDescription)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
            Toggle("Protect with a passphrase", isOn: Binding(
                get: { folderSync.isEncrypted },
                set: { wantsEncryption in
                    if wantsEncryption {
                        sheet = .setPassphrase
                    } else {
                        Task { try? await folderSync.disableEncryption() }
                    }
                }
            ))
            .disabled(folderSync.status == .needsPassphrase)
            LabeledContent("Daily snapshots, kept 30 days") {
                Button("Restore…") { sheet = .snapshots }
            }
        }
    }

    private var otherMacsDescription: String {
        folderSync.otherMacs.sorted { $0.value > $1.value }
            .map { device, date in String(localized: "\(device.name), \(date.formatted(.relative(presentation: .named)))") }
            .joined(separator: "\n")
    }

    private var footer: String {
        switch choice {
        case .off:
            return String(localized: "Your library stays on this Mac.")
        case .dropbox, .googleDrive, .otherFolder:
            if !folderSync.isAvailable {
                return String(localized: "Folder sync isn’t available in sample-data sessions.")
            }
            if let provider = choice.provider {
                return String(localized: "Typio keeps its files in \(provider.name), in \(provider.typioFolderPath). On each of your Macs, sign in to the same \(provider.name) account and choose \(provider.name) here. No Typio account is needed. If the same snippet is edited on two Macs, the latest edit wins.")
            }
            return String(localized: "Choose a folder that iCloud Drive or another app keeps the same on your Macs, then choose the same folder on each Mac. Typio writes its own file there and merges the others’; no account or sign-in is needed. If the same snippet is edited on two Macs, the latest edit wins.")
        case .iCloud:
            guard CloudSync.isSupportedByBuild else {
                return String(localized: "This copy of Typio isn’t signed for iCloud. Use a folder in iCloud Drive instead: choose Other Folder, then a folder inside iCloud Drive.")
            }
            return switch accountStatus {
            case .available: String(localized: "Snippets, groups and excluded apps stay the same on every Mac signed in to your iCloud account, through your private iCloud database.")
            case .noAccount: String(localized: "Sign in to iCloud in System Settings to start syncing.")
            default: String(localized: "Keeps snippets, groups and excluded apps the same on every Mac signed in to your iCloud account.")
            }
        }
    }

    // MARK: - Choosing

    private func choose(_ new: SyncChoice) {
        guard new != choice else { return }
        switch new {
        case .off:
            apply(.off)
        case .iCloud:
            guard CloudSync.isSupportedByBuild else { return }
            apply(.iCloud)
        case .otherFolder:
            chooseFolder()
        case .dropbox, .googleDrive:
            guard let provider = new.provider, folderSync.isAvailable else { return }
            pendingChoice = new
            Task {
                let accounts = await provider.detectAccounts()
                switch accounts.count {
                case 0:
                    pendingChoice = nil
                    missingProvider = provider
                case 1:
                    await connect(to: accounts[0])
                default:
                    accountChoices = accounts
                }
            }
        }
    }

    /// Syncs through Typio's folder in a Dropbox or Google Drive account,
    /// creating it if this is the first Mac.
    private func connect(to account: CloudFolderProvider.Account) async {
        pendingChoice = SyncChoice(mode: .folder, folder: account.root)
        defer { pendingChoice = nil }
        let folder = await Task.detached(priority: .userInitiated) { account.resolvedTypioFolder() }.value
        guard let folder else {
            // An account laid out differently than expected: let the person pick.
            pendingChoice = nil
            chooseFolder(startingAt: account.root)
            return
        }
        await connect(toFolder: folder)
    }

    private func chooseFolder(startingAt start: URL? = nil) {
        guard let url = FolderSync.chooseFolder(startingAt: start) else { return }
        Task { await connect(toFolder: url) }
    }

    private func connect(toFolder url: URL) async {
        let previous = mode
        apply(.folder)
        await folderSync.connect(to: url)
        if folderSync.folder == nil {
            if case .failed(let message) = folderSync.status { connectError = message }
            apply(previous == .folder ? .off : previous)
        }
    }

    private func apply(_ new: SyncMode) {
        let old = mode
        mode = new
        SyncMode.current = new
        if old == .folder, new != .folder { folderSync.disconnect() }
    }
}

/// The ? on the Folder row: three short setup steps, where the files are,
/// one tip, and troubleshooting tucked away until it's needed.
struct FolderSyncHelp: View {
    let provider: CloudFolderProvider?
    let folder: URL?

    @State private var isShowingTroubleshooting = false

    private var appName: String { provider?.name ?? String(localized: "your sync app") }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xLarge) {
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text(provider.map { "Sync with \($0.name)" } ?? "Sync with a Folder")
                    .font(.title3.weight(.semibold))
                Text("Do this once on each Mac.")
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: Spacing.large) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    StepRow(number: index + 1, title: step.title, detail: step.detail)
                }
            }

            if let folder {
                folderCard(folder)
            }

            Label {
                Text(offlineTip)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "icloud.and.arrow.down")
                    .foregroundStyle(.tint)
            }

            Divider()

            DisclosureGroup("Another Mac isn’t showing up?", isExpanded: $isShowingTroubleshooting) {
                VStack(alignment: .leading, spacing: Spacing.small) {
                    ForEach(troubleshooting, id: \.self) { tip in
                        Label {
                            Text(tip).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                    }
                }
                .padding(.top, Spacing.small)
                .padding(.leading, Spacing.xxSmall)
            }
        }
        // The popover hangs off a Settings row, whose trailing, secondary
        // styling it would otherwise inherit.
        .multilineTextAlignment(.leading)
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.xxLarge)
        .frame(width: 360)
        .presentationBackground(Color(nsColor: .windowBackgroundColor))
    }

    private func folderCard(_ folder: URL) -> some View {
        HStack(spacing: Spacing.medium) {
            Image(systemName: "folder.fill")
                .font(.title3)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text("Typio’s folder").font(.subheadline).foregroundStyle(.secondary)
                Text(CloudFolderProvider.displayPath(for: folder))
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(folder.path(percentEncoded: false))
            }
            Spacer(minLength: Spacing.small)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                .controlSize(.small)
        }
        .padding(Spacing.large)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var steps: [(title: String, detail: String)] {
        if let provider {
            [
                (String(localized: "Install \(provider.name)"),
                 String(localized: "Sign in to the same account on every Mac.")),
                (String(localized: "Choose \(provider.name) in Typio"),
                 String(localized: "Settings › Data › Sync between Macs. Typio finds the folder.")),
                (String(localized: "That’s it"),
                 String(localized: "Snippets merge, and each Mac appears under Also syncing.")),
            ]
        } else {
            [
                (String(localized: "Pick a shared folder"),
                 String(localized: "One that iCloud Drive or another app keeps the same on every Mac.")),
                (String(localized: "Choose it on each Mac"),
                 String(localized: "Settings › Data › Other Folder…, then the same folder.")),
                (String(localized: "That’s it"),
                 String(localized: "Snippets merge, and each Mac appears under Also syncing.")),
            ]
        }
    }

    private var offlineTip: String {
        switch provider {
        case .dropbox:
            String(localized: "For changes to arrive right away, Control-click the Typio folder in Finder and choose Make Available Offline.")
        case .googleDrive:
            String(localized: "For changes to arrive right away, Control-click the Typio folder in Finder and choose Available Offline.")
        case nil:
            String(localized: "For changes to arrive right away, keep the folder downloaded. In iCloud Drive, Control-click it and choose Keep Downloaded.")
        }
    }

    private var troubleshooting: [String] {
        var tips = [String]()
        if let provider {
            tips.append(String(localized: "Both Macs use the same \(provider.name) account."))
            tips.append(String(localized: "\(provider.name) has finished syncing (see its menu bar icon)."))
        } else {
            tips.append(String(localized: "Both Macs chose the same folder."))
        }
        tips.append(String(localized: "The folder above matches on both Macs."))
        tips.append(String(localized: "Click Sync Now on both Macs."))
        return tips
    }
}

/// A numbered step: a tinted number, a short title and one line of detail.
private struct StepRow: View {
    let number: Int
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.large) {
            Text(number, format: .number)
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.tint))
                .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] }
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text(title).fontWeight(.medium)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Synced 2 minutes ago", "Syncing…", or what's wrong.
struct SyncStatusLabel: View {
    let status: FolderSync.Status

    var body: some View {
        switch status {
        case .off:
            Label("Not syncing", systemImage: "pause.circle")
        case .syncing:
            Label("Syncing…", systemImage: "arrow.triangle.2.circlepath")
        case .synced(let date):
            Label {
                Text("Synced \(date.formatted(.relative(presentation: .named)))")
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(StatusColor.success)
            }
        case .needsPassphrase:
            Label {
                Text("Needs this folder’s passphrase")
            } icon: {
                Image(systemName: "lock.fill").foregroundStyle(StatusColor.warning)
            }
        case .failed(let message):
            Label {
                Text(message).lineLimit(2)
            } icon: {
                Image(systemName: Symbol.warning).foregroundStyle(StatusColor.critical)
            }
        }
    }
}

/// Sets a new passphrase, or unlocks a folder another Mac protected.
struct PassphraseSheet: View {
    enum Purpose { case protect, unlock }

    let purpose: Purpose
    let onDone: () -> Void

    @Environment(FolderSync.self) private var folderSync
    @State private var passphrase = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var isWorking = false

    private var canSubmit: Bool {
        switch purpose {
        case .protect: passphrase.count >= 8 && passphrase == confirmation
        case .unlock: !passphrase.isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.large) {
            Text(purpose == .protect ? "Protect the Sync Folder" : "Unlock the Sync Folder")
                .font(.title3.weight(.semibold))
            Text(purpose == .protect
                 ? "Files in the sync folder will be encrypted, so Dropbox or Google can’t read your snippets. You’ll enter this passphrase once on each of your other Macs. If you forget it, each Mac still has its own copy, but the folder can’t be opened."
                 : "Another Mac protected this folder with a passphrase. Enter it once; this Mac keeps it in its Keychain.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            SecureField("Passphrase", text: $passphrase)
                .textFieldStyle(.roundedBorder)
            if purpose == .protect {
                SecureField("Confirm passphrase", text: $confirmation)
                    .textFieldStyle(.roundedBorder)
                Text("At least 8 characters. A few unrelated words make a strong passphrase that’s easy to remember.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let error {
                Text(error).font(.subheadline).foregroundStyle(StatusColor.critical)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onDone)
                    .keyboardShortcut(.cancelAction)
                Button(purpose == .protect ? "Protect" : "Unlock", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit || isWorking)
            }
        }
        .padding(Spacing.xxLarge)
        .frame(width: 420)
    }

    private func submit() {
        isWorking = true
        Task {
            defer { isWorking = false }
            switch purpose {
            case .protect:
                do {
                    try await folderSync.enableEncryption(passphrase: passphrase)
                    onDone()
                } catch {
                    self.error = error.localizedDescription
                }
            case .unlock:
                if await folderSync.unlock(passphrase: passphrase) {
                    onDone()
                } else {
                    error = SyncError.wrongPassphrase.localizedDescription
                }
            }
        }
    }
}

/// Lists the folder's daily snapshots and restores one.
struct SnapshotsSheet: View {
    let onDone: () -> Void

    @Environment(FolderSync.self) private var folderSync
    @State private var selection: FolderSync.Snapshot.ID?
    @State private var result: String?
    @State private var isConfirming = false

    var body: some View {
        let snapshots = folderSync.snapshots()
        VStack(alignment: .leading, spacing: Spacing.large) {
            Text("Restore from a Snapshot").font(.title3.weight(.semibold))
            Text("Brings back snippets deleted since the snapshot, and earlier versions of ones edited since. Snippets added since are kept. The restored snippets then sync to your other Macs.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List(snapshots, selection: $selection) { snapshot in
                HStack {
                    Text(snapshot.date.formatted(date: .complete, time: .omitted))
                    Spacer()
                    Text(snapshot.macName).foregroundStyle(.secondary)
                }
            }
            .frame(height: 220)
            .overlay {
                if snapshots.isEmpty {
                    Text("No snapshots yet. The first is taken today.").foregroundStyle(.secondary)
                }
            }
            if let result {
                Text(result).font(.subheadline).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Done", action: onDone)
                    .keyboardShortcut(.cancelAction)
                Button("Restore…") { isConfirming = true }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
        }
        .padding(Spacing.xxLarge)
        .frame(width: 460)
        .confirmationDialog("Restore this snapshot?", isPresented: $isConfirming) {
            Button("Restore") { restore(snapshots.first { $0.id == selection }) }
        } message: {
            Text("Deleted snippets come back and edited ones return to how they were then, on every Mac.")
        }
    }

    private func restore(_ snapshot: FolderSync.Snapshot?) {
        guard let snapshot else { return }
        Task {
            do {
                let count = try await folderSync.restore(snapshot)
                result = count == 0
                    ? String(localized: "Nothing to restore: the library already matches that snapshot.")
                    : String(localized: "Restored \(count) snippets.")
            } catch {
                result = error.localizedDescription
            }
        }
    }
}

extension URL {
    /// The path with the home folder shown as ~, as Finder does.
    var abbreviatedPath: String {
        (path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
    }
}
