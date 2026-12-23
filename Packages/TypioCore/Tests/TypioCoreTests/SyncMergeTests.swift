import CryptoKit
import Foundation
import Testing
@testable import TypioCore

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.123456)
private func t(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

private func snippet(_ id: UUID = UUID(), name: String = "Email", shortcut: String = ";email", content: String = "hello", group: UUID? = nil, at modified: Date = t0) -> SyncSnippet {
    SyncSnippet(id: id, name: name, shortcut: shortcut, content: content, notes: "", trigger: nil, isEnabled: true, isFavorite: false,
                trashedAt: nil, groupID: group, kind: "plainText", createdAt: t0, updatedAt: modified, modifiedAt: modified)
}

private func content(_ snippets: [SyncSnippet], groups: [SyncGroup] = [], deleted: [UUID: Date] = [:]) -> SyncContent {
    SyncContent(snippets: Dictionary(uniqueKeysWithValues: snippets.map { ($0.id, $0) }),
                groups: Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) }),
                deleted: .init(snippets: deleted))
}

@Suite("Sync: stamping local changes")
struct SyncStampTests {
    @Test func unchangedItemsKeepTheirTimeAndChangedOnesGetNow() {
        let id = UUID(), other = UUID()
        let baseline = content([snippet(id, at: t(0)), snippet(other, name: "Other", at: t(0))])
        var edited = snippet(other, name: "Other", at: t(0))
        edited.content = "changed"
        var unchanged = snippet(id, at: t(0))
        unchanged.modifiedAt = t(-100) // a fresh reading has no meaningful sync time
        let stamped = SyncMerge.stamp(content([unchanged, edited]), against: baseline, now: t(50))
        #expect(stamped.snippets[id]?.modifiedAt == t(0))
        #expect(stamped.snippets[other]?.modifiedAt == t(50))
    }

    @Test func changesThatDontTouchEditDatesStillCount() {
        // Moving to the Trash doesn't change updatedAt; the content comparison catches it.
        let id = UUID()
        let baseline = content([snippet(id, at: t(0))])
        var trashed = snippet(id, at: t(0))
        trashed.trashedAt = t(10)
        #expect(SyncMerge.stamp(content([trashed]), against: baseline, now: t(10)).snippets[id]?.modifiedAt == t(10))
    }

    @Test func itemsGoneSinceTheBaselineWereDeletedNow() {
        let id = UUID()
        let stamped = SyncMerge.stamp(content([]), against: content([snippet(id)]), now: t(20))
        #expect(stamped.deleted.snippets[id] == t(20))
    }

    @Test func editsKeepTheirEditTimeSoOfflineEditsCompeteFairly() {
        let id = UUID()
        let baseline = content([snippet(id, at: t(0))])
        var edited = snippet(id, at: t(30)) // edited at t+30, synced at t+90
        edited.content = "offline edit"
        #expect(SyncMerge.stamp(content([edited]), against: baseline, now: t(90)).snippets[id]?.modifiedAt == t(30))
    }

    @Test func withoutABaselineItemsKeepTheirOwnTimes() {
        let id = UUID()
        #expect(SyncMerge.stamp(content([snippet(id, at: t(-5))]), against: nil, now: t(99)).snippets[id]?.modifiedAt == t(-5))
    }
}

@Suite("Sync: merging")
struct SyncMergeTests {
    @Test func theLatestEditWins() {
        let id = UUID()
        let mine = content([snippet(id, content: "mine", at: t(10))])
        let theirs = content([snippet(id, content: "theirs", at: t(20))])
        #expect(SyncMerge.merge([mine, theirs]).snippets[id]?.content == "theirs")
        #expect(SyncMerge.merge([theirs, mine]).snippets[id]?.content == "theirs")
    }

    @Test func equalTimesPickTheSameWinnerEverywhere() {
        let id = UUID()
        let a = content([snippet(id, content: "a", at: t(10))])
        let b = content([snippet(id, content: "b", at: t(10))])
        #expect(SyncMerge.merge([a, b]) == SyncMerge.merge([b, a]))
    }

    @Test func deletionsBeatOlderEditsButNotNewerOnes() {
        let id = UUID()
        let edited = content([snippet(id, at: t(10))])
        #expect(SyncMerge.merge([edited, content([], deleted: [id: t(20)])]).snippets[id] == nil)
        #expect(SyncMerge.merge([edited, content([], deleted: [id: t(5)])]).snippets[id] != nil)
    }

    @Test func everyonesAdditionsAreKept() {
        let a = snippet(name: "A"), b = snippet(name: "B")
        #expect(SyncMerge.merge([content([a]), content([b])]).snippets.count == 2)
    }

    @Test func snippetsInADeletedGroupBecomeUngrouped() {
        let groupID = UUID()
        let group = SyncGroup(id: groupID, name: "Work", sortOrder: 0, createdAt: t0, modifiedAt: t(0))
        let member = snippet(group: groupID, at: t(0))
        let deleted = SyncContent(deleted: .init(groups: [groupID: t(5)]))
        let merged = SyncMerge.merge([content([member], groups: [group]), deleted])
        #expect(merged.groups.isEmpty)
        #expect(merged.snippets[member.id]?.groupID == nil)
    }

    @Test func settingsAndExclusionsFollowTheSameRules() {
        let older = SyncContent(exclusions: ["com.game": .init(bundleIdentifier: "com.game", displayName: "Game", createdAt: t0, modifiedAt: t(1))],
                                settings: ["trigger": .init(value: .string("space"), modifiedAt: t(1))])
        let newer = SyncContent(settings: ["trigger": .init(value: .string("tab"), modifiedAt: t(2))],
                                deleted: .init(exclusions: ["com.game": t(3)]))
        let merged = SyncMerge.merge([older, newer])
        #expect(merged.settings["trigger"]?.value == .string("tab"))
        #expect(merged.exclusions.isEmpty)
    }

    @Test func oldDeletionsAreForgotten() {
        let id = UUID()
        let pruned = SyncMerge.pruned(content([], deleted: [id: t(0)]), now: t(SyncMerge.tombstoneLifetime + 1))
        #expect(pruned.deleted.snippets.isEmpty)
    }

    @Test func usageAddsUpAcrossMacs() {
        let id = UUID()
        let total = SyncMerge.totalUsage([
            [id: SyncUsage(count: 3, lastUsedAt: t(5))],
            [id: SyncUsage(count: 2, lastUsedAt: t(9))],
        ])
        #expect(total[id] == SyncUsage(count: 5, lastUsedAt: t(9)))
    }

    @Test func identicalSnippetsMadeOnEachMacAreDeduplicatedOnFirstConnection() {
        let local = content([snippet(name: "Hello", shortcut: ";hello", content: "Hi!"), snippet(name: "Mine only")])
        let folder = content([snippet(name: "Hello", shortcut: ";hello", content: "Hi!")])
        let duplicates = SyncMerge.duplicatesOnFirstConnection(local: local, folder: folder)
        #expect(duplicates.count == 1)
        #expect(local.snippets[duplicates.first!]?.name == "Hello")
    }
}

@Suite("Sync: files")
struct SyncFileTests {
    @Test func documentsRoundTripExactly() throws {
        let id = UUID()
        var content = content([snippet(id, group: UUID(), at: t(1.000001))], deleted: [UUID(): t(2)])
        content.settings["sound"] = .init(value: .data(Data([1, 2, 3])), modifiedAt: t(3))
        content.exclusions["com.x"] = .init(bundleIdentifier: "com.x", displayName: "X", createdAt: t0, modifiedAt: t(4))
        let document = SyncDocument(device: .init(id: UUID(), name: "Mac"), writtenAt: t(9), content: content,
                                    usage: [id: SyncUsage(count: 4, lastUsedAt: t(8))])
        let data = try document.encoded()
        #expect(try SyncDocument.decode(data) == document)
        #expect(try document.encoded() == data, "Same library, same bytes")
    }

    @Test func otherFilesAreRejected() {
        #expect(throws: SyncError.damaged) { try SyncDocument.decode(Data("not json".utf8)) }
        #expect(throws: SyncError.notASyncFile) { try SyncDocument.decode(Data(#"{"format":"x","version":1}"#.utf8)) }
    }

    @Test func newerVersionsAreRefusedRatherThanMisread() throws {
        var json = try JSONSerialization.jsonObject(with: SyncDocument(device: .init(id: UUID(), name: "M"), content: SyncContent(), usage: [:]).encoded()) as! [String: Any]
        json["version"] = 99
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: SyncError.newerVersion(99)) { try SyncDocument.decode(data) }
    }
}

@Suite("Sync: encryption")
struct SyncCryptoTests {
    @Test func sealedDataOpensOnlyWithTheRightPassphrase() throws {
        let (encryption, key) = try SyncCrypto.newEncryption(passphrase: "correct horse")
        let sealed = try SyncCrypto.seal(Data("secret snippets".utf8), with: key)
        #expect(SyncCrypto.isSealed(sealed))
        #expect(!sealed.contains(Data("secret".utf8)))

        let unlocked = try SyncCrypto.unlock(encryption, passphrase: "correct horse")
        #expect(try SyncCrypto.open(sealed, with: unlocked) == Data("secret snippets".utf8))
        #expect(throws: SyncError.wrongPassphrase) { try SyncCrypto.unlock(encryption, passphrase: "wrong") }
    }

    @Test func tamperingIsDetected() throws {
        let (_, key) = try SyncCrypto.newEncryption(passphrase: "p")
        var sealed = try SyncCrypto.seal(Data("text".utf8), with: key)
        sealed[sealed.count - 1] ^= 0xFF
        #expect(throws: SyncError.wrongPassphrase) { try SyncCrypto.open(sealed, with: key) }
    }

    @Test func plainDataPassesThrough() throws {
        #expect(try SyncCrypto.open(Data("plain".utf8), with: SymmetricKey(size: .bits256)) == Data("plain".utf8))
    }

    @Test func manifestsRoundTrip() throws {
        let (encryption, _) = try SyncCrypto.newEncryption(passphrase: "p")
        let manifest = SyncFolderManifest(encryption: encryption)
        #expect(try SyncFolderManifest.decode(manifest.encoded()) == manifest)
    }
}
