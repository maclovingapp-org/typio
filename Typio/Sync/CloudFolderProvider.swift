import Foundation

/// Cloud apps whose folder Typio finds by itself, so every Mac lands on the
/// same sync folder without anyone browsing for it.
///
/// Detection reads only the folder names in ~/Library/CloudStorage. The cloud
/// folders themselves can be slow to read (the cloud app may download first),
/// so anything that looks inside them runs off the main thread.
nonisolated enum CloudFolderProvider: String, CaseIterable, Identifiable, Sendable {
    case dropbox
    case googleDrive

    var id: Self { self }

    var name: String {
        switch self {
        case .dropbox: "Dropbox"
        case .googleDrive: "Google Drive"
        }
    }

    var downloadURL: URL {
        switch self {
        case .dropbox: URL(string: "https://www.dropbox.com/install")!
        case .googleDrive: URL(string: "https://www.google.com/drive/download/")!
        }
    }

    /// Where Typio's folder sits inside the account, as people see it.
    var typioFolderPath: String {
        switch self {
        case .dropbox: "Apps/Typio"
        case .googleDrive: "My Drive/Typio"
        }
    }

    /// One signed-in account of a cloud app on this Mac.
    struct Account: Identifiable, Hashable, Sendable {
        let provider: CloudFolderProvider
        /// The account's folder, such as ~/Library/CloudStorage/Dropbox.
        let root: URL
        /// "Personal", "name@gmail.com"; nil for an account the app doesn't name.
        let label: String?

        var id: URL { root }

        /// "Dropbox", or "Google Drive (name@gmail.com)" when it says which account.
        var title: String {
            label.map { "\(provider.name) (\($0))" } ?? provider.name
        }

        /// The folder Typio syncs through; its "Typio Sync" folder goes inside.
        var typioFolder: URL {
            root.appending(path: provider.typioFolderPath, directoryHint: .isDirectory)
        }

        /// The folder to sync through, or nil when the account doesn't look
        /// as expected (Google Drive without "My Drive", say). Reads the disk.
        func resolvedTypioFolder() -> URL? {
            switch provider {
            case .dropbox:
                return typioFolder
            case .googleDrive:
                let myDrive = root.appending(path: "My Drive", directoryHint: .isDirectory)
                return FileManager.default.fileExists(atPath: myDrive.path(percentEncoded: false)) ? typioFolder : nil
            }
        }

        /// True when another Mac already syncs through this account. Reads the disk.
        func hasTypioSyncFolder() -> Bool {
            let manifest = typioFolder
                .appending(path: SyncFolderLayout.folderName, directoryHint: .isDirectory)
                .appending(path: "folder.json")
            return FileManager.default.fileExists(atPath: manifest.path(percentEncoded: false))
        }
    }

    static var cloudStorage: URL {
        debugRoot?.appending(path: "Library/CloudStorage", directoryHint: .isDirectory)
            ?? URL.homeDirectory.appending(path: "Library/CloudStorage", directoryHint: .isDirectory)
    }

    /// Where a legacy ~/Dropbox would be.
    static var home: URL { debugRoot ?? .homeDirectory }

    /// Debug only: a stand-in home folder (`-TypioCloudStorageRoot <path>`),
    /// so scripted checks never touch the real Dropbox or Google Drive.
    private static var debugRoot: URL? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "TypioCloudStorageRoot").map { URL(filePath: $0, directoryHint: .isDirectory) }
        #else
        nil
        #endif
    }

    /// The accounts of this app set up on this Mac, from the folder names in
    /// CloudStorage. Older Dropbox installs keep ~/Dropbox instead.
    func accounts(cloudStorage: URL = Self.cloudStorage, home: URL = Self.home) -> [Account] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: cloudStorage.path(percentEncoded: false))) ?? []
        var accounts = names.sorted().compactMap { name -> Account? in
            guard let label = accountLabel(forFolderNamed: name) else { return nil }
            return Account(provider: self, root: cloudStorage.appending(path: name, directoryHint: .isDirectory), label: label.isEmpty ? nil : label)
        }
        if self == .dropbox, accounts.isEmpty {
            let legacy = home.appending(path: "Dropbox", directoryHint: .isDirectory)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: legacy.path(percentEncoded: false), isDirectory: &isDirectory), isDirectory.boolValue {
                accounts.append(Account(provider: self, root: legacy, label: nil))
            }
        }
        return accounts
    }

    /// For a CloudStorage folder of this app, the account's label ("" when
    /// unnamed); nil for anyone else's folder.
    func accountLabel(forFolderNamed name: String) -> String? {
        switch self {
        case .dropbox:
            if name == "Dropbox" { return "" }
            guard name.hasPrefix("Dropbox-") else { return nil }
            return String(name.dropFirst("Dropbox-".count))
        case .googleDrive:
            guard name.hasPrefix("GoogleDrive-") else { return nil }
            return String(name.dropFirst("GoogleDrive-".count))
        }
    }

    /// The app that keeps a folder in sync, if Typio knows it.
    static func provider(for folder: URL, cloudStorage: URL = Self.cloudStorage, home: URL = Self.home) -> CloudFolderProvider? {
        let parts = folder.standardizedFileURL.pathComponents
        let storage = cloudStorage.standardizedFileURL.pathComponents
        if parts.count > storage.count, Array(parts.prefix(storage.count)) == storage {
            let name = parts[storage.count]
            return allCases.first { $0.accountLabel(forFolderNamed: name) != nil }
        }
        let legacyDropbox = home.appending(path: "Dropbox").standardizedFileURL.pathComponents
        if parts.count >= legacyDropbox.count, Array(parts.prefix(legacyDropbox.count)) == legacyDropbox {
            return .dropbox
        }
        return nil
    }

    /// "Dropbox › Apps › Typio › Typio Sync" for a folder in a known cloud
    /// app; otherwise the path with ~ for the home folder.
    static func displayPath(for folder: URL, cloudStorage: URL = Self.cloudStorage) -> String {
        let parts = folder.standardizedFileURL.pathComponents
        let storage = cloudStorage.standardizedFileURL.pathComponents
        if parts.count > storage.count, Array(parts.prefix(storage.count)) == storage,
           let provider = provider(for: folder, cloudStorage: cloudStorage) {
            return ([provider.name] + parts.dropFirst(storage.count + 1)).joined(separator: " › ")
        }
        return (folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
    }

    /// Off the main thread: the accounts set up on this Mac.
    func detectAccounts() async -> [Account] {
        await Task.detached(priority: .userInitiated) { self.accounts() }.value
    }

    /// Off the main thread: an account another Mac already syncs through.
    static func existingTypioSync() async -> Account? {
        await Task.detached(priority: .utility) {
            allCases.lazy.flatMap { $0.accounts() }.first { $0.hasTypioSyncFolder() }
        }.value
    }
}
