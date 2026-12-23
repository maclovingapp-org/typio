import SwiftData

/// The current schema: `TypioSchemaV2` plus typing history (`TypingStat`).
/// It stays compatible with iCloud sync: no unique constraints (`SyncMaintenance`
/// merges duplicates instead), defaults on everything, optional relationships.
///
/// Future model changes add a `TypioSchemaV4` and a migration stage rather
/// than editing these types in place.
enum TypioSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)

    static var models: [any PersistentModel.Type] {
        [Snippet.self, SnippetGroup.self, AppExclusion.self, TypingStat.self]
    }
}

enum TypioMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [TypioSchemaV1.self, TypioSchemaV2.self, TypioSchemaV3.self] }

    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: TypioSchemaV1.self, toVersion: TypioSchemaV2.self),
            .lightweight(fromVersion: TypioSchemaV2.self, toVersion: TypioSchemaV3.self),
        ]
    }
}

typealias Snippet = TypioSchemaV3.Snippet
typealias SnippetGroup = TypioSchemaV3.SnippetGroup
typealias AppExclusion = TypioSchemaV3.AppExclusion
typealias TypingStat = TypioSchemaV3.TypingStat
