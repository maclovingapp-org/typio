import Foundation
import SwiftData

/// The first shipped schema, frozen exactly as it was so existing libraries
/// can be migrated. Don't edit these types; change `TypioSchemaV2` instead.
enum TypioSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [Snippet.self, SnippetGroup.self, AppExclusion.self]
    }

    @Model
    final class Snippet {
        @Attribute(.unique) var id: UUID = UUID()
        var name: String = ""
        var shortcut: String = ""
        var content: String = ""
        var notes: String = ""
        var triggerOverrideRaw: String?
        var isEnabled: Bool = true
        var isFavorite: Bool = false
        var kindRaw: String = "plainText"
        var createdAt: Date = Date.now
        var updatedAt: Date = Date.now
        var trashedAt: Date?
        var usageCount: Int = 0
        var lastUsedAt: Date?
        var group: SnippetGroup?

        init(name: String = "", shortcut: String = "", content: String = "", group: SnippetGroup? = nil) {
            self.name = name
            self.shortcut = shortcut
            self.content = content
            self.group = group
        }
    }

    @Model
    final class SnippetGroup {
        @Attribute(.unique) var id: UUID = UUID()
        var name: String = ""
        var sortOrder: Int = 0
        var createdAt: Date = Date.now
        var updatedAt: Date = Date.now
        @Relationship(deleteRule: .nullify, inverse: \Snippet.group)
        var snippets: [Snippet] = []

        init(name: String, sortOrder: Int) {
            self.name = name
            self.sortOrder = sortOrder
        }
    }

    @Model
    final class AppExclusion {
        @Attribute(.unique) var bundleIdentifier: String = ""
        var displayName: String = ""
        var createdAt: Date = Date.now

        init(bundleIdentifier: String, displayName: String) {
            self.bundleIdentifier = bundleIdentifier
            self.displayName = displayName
        }
    }
}
