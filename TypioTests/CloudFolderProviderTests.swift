import Foundation
import Testing
@testable import Typio

@Suite("Finding Dropbox and Google Drive")
struct CloudFolderProviderTests {
    let scratch = URL.temporaryDirectory.appending(path: "TypioCloudTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    var storage: URL { scratch.appending(path: "Library/CloudStorage", directoryHint: .isDirectory) }
    var home: URL { scratch.appending(path: "home", directoryHint: .isDirectory) }

    func make(_ path: String, in base: URL) throws {
        try FileManager.default.createDirectory(at: base.appending(path: path), withIntermediateDirectories: true)
    }

    @Test func findsAccountsByFolderName() throws {
        try make("Dropbox", in: storage)
        try make("Dropbox-Work", in: storage)
        try make("GoogleDrive-me@example.com/My Drive", in: storage)
        try make("OneDrive-Personal", in: storage)

        let dropbox = CloudFolderProvider.dropbox.accounts(cloudStorage: storage, home: home)
        #expect(dropbox.map(\.label) == [nil, "Work"])
        #expect(dropbox[0].typioFolder.path(percentEncoded: false).hasSuffix("CloudStorage/Dropbox/Apps/Typio/"))

        let drive = CloudFolderProvider.googleDrive.accounts(cloudStorage: storage, home: home)
        #expect(drive.map(\.title) == ["Google Drive (me@example.com)"])
        #expect(drive[0].resolvedTypioFolder()?.path(percentEncoded: false).hasSuffix("My Drive/Typio/") == true)
    }

    @Test func googleDriveWithoutMyDriveIsNotGuessed() throws {
        try make("GoogleDrive-me@example.com", in: storage)
        let drive = CloudFolderProvider.googleDrive.accounts(cloudStorage: storage, home: home)
        #expect(drive.count == 1)
        #expect(drive[0].resolvedTypioFolder() == nil)
    }

    @Test func fallsBackToLegacyDropboxFolder() throws {
        try make("Dropbox", in: home)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        let dropbox = CloudFolderProvider.dropbox.accounts(cloudStorage: storage, home: home)
        #expect(dropbox.map(\.root.lastPathComponent) == ["Dropbox"])
        #expect(CloudFolderProvider.googleDrive.accounts(cloudStorage: storage, home: home).isEmpty)
    }

    @Test func recognisesTheAppBehindAFolder() {
        func provider(_ path: String) -> CloudFolderProvider? {
            CloudFolderProvider.provider(for: scratch.appending(path: path), cloudStorage: storage, home: home)
        }
        #expect(provider("Library/CloudStorage/Dropbox/Apps/Typio/Typio Sync") == .dropbox)
        #expect(provider("Library/CloudStorage/Dropbox-Work/Typio Sync") == .dropbox)
        #expect(provider("Library/CloudStorage/GoogleDrive-me@example.com/My Drive/Typio") == .googleDrive)
        #expect(provider("home/Dropbox/Typio Sync") == .dropbox)
        #expect(provider("Library/CloudStorage/OneDrive-Personal/Typio") == nil)
        #expect(provider("home/Documents/Typio Sync") == nil)
        #expect(provider("Library/CloudStorage") == nil)
    }

    @Test func spotsAFolderAnotherMacAlreadyUses() throws {
        try make("Dropbox/Apps/Typio/Typio Sync", in: storage)
        let account = try #require(CloudFolderProvider.dropbox.accounts(cloudStorage: storage, home: home).first)
        #expect(!account.hasTypioSyncFolder())
        try Data("{}".utf8).write(to: account.typioFolder.appending(path: "Typio Sync/folder.json"))
        #expect(account.hasTypioSyncFolder())
    }
}

extension CloudFolderProviderTests {
    @Test func showsFoldersAsBreadcrumbs() {
        #expect(CloudFolderProvider.displayPath(for: storage.appending(path: "Dropbox/Apps/Typio/Typio Sync"), cloudStorage: storage)
                == "Dropbox › Apps › Typio › Typio Sync")
        #expect(CloudFolderProvider.displayPath(for: storage.appending(path: "GoogleDrive-me@example.com/My Drive/Typio"), cloudStorage: storage)
                == "Google Drive › My Drive › Typio")
    }
}
