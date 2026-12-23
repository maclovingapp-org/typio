import Foundation
import SwiftData
import Testing
@testable import Typio

@MainActor
@Suite("Schema migration")
struct SchemaMigrationTests {
    @Test func aVersion1LibraryOpensWithEverythingIntact() throws {
        let directory = URL.temporaryDirectory.appending(path: "TypioMigration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "Typio.store")

        let snippetID: UUID
        let groupID: UUID
        do {
            let schema = Schema(versionedSchema: TypioSchemaV1.self)
            // CloudKit off explicitly: with iCloud entitlements SwiftData
            // turns it on by default, and V1 isn't CloudKit-compatible.
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
            let context = container.mainContext
            let group = TypioSchemaV1.SnippetGroup(name: "Work", sortOrder: 0)
            let snippet = TypioSchemaV1.Snippet(name: "Email", shortcut: ";email", content: "hello@example.com", group: group)
            snippet.usageCount = 3
            context.insert(group)
            context.insert(snippet)
            context.insert(TypioSchemaV1.AppExclusion(bundleIdentifier: "com.example.game", displayName: "Game"))
            try context.save()
            snippetID = snippet.id
            groupID = group.id
        }

        let schema = Schema(versionedSchema: TypioSchemaV3.self)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: TypioMigrationPlan.self,
            configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        )
        let context = container.mainContext
        let snippets = try context.fetch(FetchDescriptor<Snippet>())
        let groups = try context.fetch(FetchDescriptor<SnippetGroup>())
        let exclusions = try context.fetch(FetchDescriptor<AppExclusion>())

        #expect(snippets.count == 1)
        #expect(snippets.first?.id == snippetID)
        #expect(snippets.first?.shortcut == ";email")
        #expect(snippets.first?.usageCount == 3)
        #expect(snippets.first?.group?.id == groupID)
        #expect(groups.first?.snippets?.count == 1)
        #expect(exclusions.map(\.bundleIdentifier) == ["com.example.game"])
    }
}

@MainActor
@Suite("Merging synced duplicates")
struct SyncMaintenanceTests {
    let container = TestContainers.make()
    var context: ModelContext { container.mainContext }

    @Test func duplicateSnippetsKeepTheNewestEdit() throws {
        let id = UUID()
        let older = Snippet(name: "Old", shortcut: ";a", content: "old")
        older.id = id
        older.updatedAt = .distantPast
        older.usageCount = 5
        let newer = Snippet(name: "New", shortcut: ";a", content: "new")
        newer.id = id
        newer.lastUsedAt = .now
        let other = Snippet(name: "Other", shortcut: ";b", content: "b")
        [older, newer, other].forEach(context.insert)
        try context.save()

        #expect(SyncMaintenance.mergeDuplicates(in: context) == 1)
        let snippets = try context.fetch(FetchDescriptor<Snippet>(sortBy: [SortDescriptor(\.name)]))
        #expect(snippets.map(\.name) == ["New", "Other"])
        #expect(snippets.first?.usageCount == 5)
        #expect(snippets.first?.lastUsedAt != nil)
    }

    @Test func duplicateGroupsMergeTheirSnippets() throws {
        let id = UUID()
        let first = SnippetGroup(name: "Work", sortOrder: 0)
        first.id = id
        first.updatedAt = .distantPast
        let second = SnippetGroup(name: "Work", sortOrder: 0)
        second.id = id
        let a = Snippet(name: "A", group: first)
        let b = Snippet(name: "B", group: second)
        [first, second].forEach(context.insert)
        [a, b].forEach(context.insert)
        try context.save()

        #expect(SyncMaintenance.mergeDuplicates(in: context) == 1)
        let groups = try context.fetch(FetchDescriptor<SnippetGroup>())
        #expect(groups.count == 1)
        #expect(a.group === groups.first)
        #expect(b.group === groups.first)
    }

    @Test func duplicateExclusionsCollapse() throws {
        context.insert(AppExclusion(bundleIdentifier: "com.example.game", displayName: "Game"))
        context.insert(AppExclusion(bundleIdentifier: "com.example.game", displayName: "Game"))
        context.insert(AppExclusion(bundleIdentifier: "com.example.other", displayName: "Other"))
        try context.save()

        #expect(SyncMaintenance.mergeDuplicates(in: context) == 1)
        let exclusions = try context.fetch(FetchDescriptor<AppExclusion>())
        #expect(Set(exclusions.map(\.bundleIdentifier)) == ["com.example.game", "com.example.other"])
    }

    @Test func aTidyLibraryIsLeftAlone() throws {
        context.insert(Snippet(name: "A", shortcut: ";a"))
        try context.save()
        #expect(SyncMaintenance.mergeDuplicates(in: context) == 0)
    }

    @Test func testBuildsNeverSync() {
        #expect(!CloudSync.isActive)
    }
}
