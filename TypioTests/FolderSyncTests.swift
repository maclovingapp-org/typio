import Foundation
import SwiftData
import Testing
import TypioCore
@testable import Typio

/// Two Macs, simulated: each has its own library, settings and Keychain,
/// and they sync through one shared folder, as Dropbox would keep it.
@MainActor
final class SimulatedMac {
    let container = TestContainers.make()
    let defaults: UserDefaults
    let library: LibraryIndex
    let sync: FolderSync
    var context: ModelContext { container.mainContext }
    var store: SnippetStore { SnippetStore(context: context) }

    init(_ name: String, keys: SyncKeyStore = MemorySyncKeyStore(), scratch: URL) {
        defaults = UserDefaults(suiteName: "app.typio.tests.\(UUID().uuidString)")!
        library = LibraryIndex(context: container.mainContext)
        sync = FolderSync(
            context: container.mainContext, library: library, defaults: defaults, keyStore: keys,
            stateDirectory: scratch.appending(path: "state-\(name)"), device: SyncDevice(id: UUID(), name: name),
            observesChanges: false
        )
    }

    @discardableResult
    func add(_ name: String, shortcut: String = "", content: String = "") -> Snippet {
        let snippet = Snippet(name: name, shortcut: shortcut, content: content)
        context.insert(snippet)
        context.saveChanges()
        return snippet
    }

    func snippet(named name: String) -> Snippet? {
        ((try? context.fetch(FetchDescriptor<Snippet>())) ?? []).first { $0.name == name }
    }

    var names: Set<String> {
        Set(((try? context.fetch(FetchDescriptor<Snippet>())) ?? []).map(\.name))
    }
}

@MainActor
@Suite("Folder sync between Macs", .serialized)
struct FolderSyncTests {
    let scratch = URL.temporaryDirectory.appending(path: "TypioSyncTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    var folder: URL { scratch.appending(path: "Dropbox", directoryHint: .isDirectory) }

    init() throws {
        try FileManager.default.createDirectory(at: scratch.appending(path: "Dropbox"), withIntermediateDirectories: true)
    }

    func connected(_ macs: SimulatedMac...) async {
        for mac in macs { await mac.sync.connect(to: folder) }
    }

    @Test func aSnippetAddedOnOneMacAppearsOnTheOther() async throws {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        a.add("Email", shortcut: ";email", content: "hello@example.com")
        await connected(a, b)
        #expect(b.names == ["Email"])
        #expect(b.snippet(named: "Email")?.content == "hello@example.com")
        #expect(b.sync.otherMacs.keys.map(\.name) == ["A"])
        if case .synced = b.sync.status {} else { Issue.record("B should be synced, is \(b.sync.status)") }
    }

    @Test func editsTrashAndDeletesFlowBothWays() async throws {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        a.add("Email", content: "v1")
        a.add("Old")
        await connected(a, b)

        let email = try #require(b.snippet(named: "Email"))
        email.content = "v2"
        email.touch()
        b.context.saveChanges()
        await b.sync.syncNow()
        await a.sync.syncNow()
        #expect(a.snippet(named: "Email")?.content == "v2")

        a.store.moveToTrash([try #require(a.snippet(named: "Old"))])
        await a.sync.syncNow()
        await b.sync.syncNow()
        #expect(b.snippet(named: "Old")?.isInTrash == true)

        a.store.deletePermanently([try #require(a.snippet(named: "Old"))])
        await a.sync.syncNow()
        await b.sync.syncNow()
        #expect(b.names == ["Email"])
    }

    @Test func theLatestEditWins() async throws {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        a.add("Email", content: "original")
        await connected(a, b)

        // Both edit while "offline": A first, B a moment later. A syncs last,
        // but B's edit is newer, so it wins.
        let onA = try #require(a.snippet(named: "Email"))
        onA.content = "A's older edit"
        onA.touch()
        a.context.saveChanges()
        try await Task.sleep(for: .milliseconds(20))
        let onB = try #require(b.snippet(named: "Email"))
        onB.content = "B's newer edit"
        onB.touch()
        b.context.saveChanges()

        await b.sync.syncNow()
        await a.sync.syncNow()
        await b.sync.syncNow()
        #expect(a.snippet(named: "Email")?.content == "B's newer edit")
        #expect(b.snippet(named: "Email")?.content == "B's newer edit")
    }

    @Test func groupsFollowTheirSnippets() async throws {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        let group = a.store.createGroup(named: "Work")
        let snippet = a.add("Email")
        a.store.move([snippet], to: group)
        await connected(a, b)
        #expect(b.snippet(named: "Email")?.group?.name == "Work")

        a.store.delete(group)
        await a.sync.syncNow()
        await b.sync.syncNow()
        #expect(b.store.groups().isEmpty)
        #expect(b.snippet(named: "Email")?.group == nil)
    }

    @Test func usageAddsUpWithoutCountingTwice() async throws {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        a.add("Email")
        await connected(a, b)

        func use(_ mac: SimulatedMac, _ times: Int) throws {
            let snippet = try #require(mac.snippet(named: "Email"))
            snippet.usageCount += times
            snippet.lastUsedAt = .now
            mac.context.saveChanges()
        }
        try use(a, 2)
        try use(b, 3)
        await a.sync.syncNow()
        await b.sync.syncNow()
        await a.sync.syncNow()
        #expect(a.snippet(named: "Email")?.usageCount == 5)
        #expect(b.snippet(named: "Email")?.usageCount == 5)

        // Syncing again changes nothing; one more use adds exactly one.
        await a.sync.syncNow()
        await b.sync.syncNow()
        #expect(b.snippet(named: "Email")?.usageCount == 5)
        try use(a, 1)
        await a.sync.syncNow()
        await b.sync.syncNow()
        #expect(b.snippet(named: "Email")?.usageCount == 6)
        #expect(a.snippet(named: "Email")?.usageCount == 6)
    }

    @Test func settingsAndExcludedAppsSync() async throws {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        a.defaults.set("tab", forKey: SettingsKey.defaultTrigger)
        a.context.insert(AppExclusion(bundleIdentifier: "com.example.game", displayName: "Game"))
        a.context.saveChanges()
        await connected(a, b)
        #expect(b.defaults.string(forKey: SettingsKey.defaultTrigger) == "tab")
        #expect((try b.context.fetch(FetchDescriptor<AppExclusion>())).map(\.bundleIdentifier) == ["com.example.game"])

        b.defaults.set(";", forKey: SettingsKey.shortcutPrefix)
        for exclusion in try b.context.fetch(FetchDescriptor<AppExclusion>()) { b.context.delete(exclusion) }
        b.context.saveChanges()
        await b.sync.syncNow()
        await a.sync.syncNow()
        #expect(a.defaults.string(forKey: SettingsKey.shortcutPrefix) == ";")
        #expect(try a.context.fetch(FetchDescriptor<AppExclusion>()).isEmpty)
    }

    @Test func connectingAMacWithItsOwnSnippetsMergesWithoutDuplicates() async throws {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        a.add("Hello", shortcut: ";hello", content: "Hi!")
        a.add("Only on A")
        b.add("Hello", shortcut: ";hello", content: "Hi!")
        b.add("Only on B")
        await connected(a, b)
        await a.sync.syncNow()
        #expect(b.names == ["Hello", "Only on A", "Only on B"])
        #expect(a.names == ["Hello", "Only on A", "Only on B"])
        #expect(b.library.records.count == 3)
    }

    @Test func anEncryptedFolderNeedsThePassphraseOnEachMac() async throws {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        a.add("Secret Address", content: "1 Private Lane")
        await a.sync.connect(to: folder)
        try await a.sync.enableEncryption(passphrase: "correct horse")

        let macs = folder.appending(path: "Typio Sync/Macs")
        for file in try FileManager.default.contentsOfDirectory(at: macs, includingPropertiesForKeys: nil) {
            let data = try Data(contentsOf: file)
            #expect(SyncCrypto.isSealed(data))
            #expect(!data.contains(Data("Private Lane".utf8)))
        }

        await b.sync.connect(to: folder)
        #expect(b.sync.status == .needsPassphrase)
        #expect(b.names.isEmpty)
        #expect(await b.sync.unlock(passphrase: "wrong") == false)
        #expect(await b.sync.unlock(passphrase: "correct horse"))
        #expect(b.names == ["Secret Address"])
    }

    @Test func aSnapshotBringsBackADeletedSnippetEverywhere() async throws {
        let a = SimulatedMac("A", scratch: scratch), b = SimulatedMac("B", scratch: scratch)
        a.add("Keep me", content: "precious")
        await connected(a, b)
        let snapshot = try #require(a.sync.snapshots().first)

        b.store.deletePermanently([try #require(b.snippet(named: "Keep me"))])
        await b.sync.syncNow()
        await a.sync.syncNow()
        #expect(a.names.isEmpty)

        #expect(try await a.sync.restore(snapshot) == 1)
        await b.sync.syncNow()
        #expect(a.snippet(named: "Keep me")?.content == "precious")
        #expect(b.snippet(named: "Keep me")?.content == "precious")
    }

    @Test func nothingIsWrittenWhenNothingChanged() async throws {
        let a = SimulatedMac("A", scratch: scratch)
        a.add("Email")
        await a.sync.connect(to: folder)
        let file = try #require(FileManager.default.contentsOfDirectory(at: folder.appending(path: "Typio Sync/Macs"), includingPropertiesForKeys: nil).first)
        let written = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        try await Task.sleep(for: .milliseconds(50))
        await a.sync.syncNow()
        #expect(try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == written)
    }
}
