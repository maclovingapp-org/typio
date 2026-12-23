import Foundation
import SwiftData

/// What a save changed, from `ModelContext.didSave`'s user info, read on
/// the posting thread. Lets observers update only what changed instead of
/// refetching the library.
nonisolated struct SavedChanges: Sendable {
    let inserted: [PersistentIdentifier]
    let updated: [PersistentIdentifier]
    let deleted: [PersistentIdentifier]
    /// False when the save didn't say what changed; then everything is reloaded.
    let isComplete: Bool

    init(_ notification: Notification) {
        let info = notification.userInfo ?? [:]
        func identifiers(_ key: ModelContext.NotificationKey) -> [PersistentIdentifier]? {
            info[key.rawValue] as? [PersistentIdentifier]
        }
        inserted = identifiers(.insertedIdentifiers) ?? []
        updated = identifiers(.updatedIdentifiers) ?? []
        deleted = identifiers(.deletedIdentifiers) ?? []
        isComplete = info[ModelContext.NotificationKey.invalidatedAllIdentifiers.rawValue] == nil
            && (identifiers(.insertedIdentifiers) != nil || identifiers(.updatedIdentifiers) != nil || identifiers(.deletedIdentifiers) != nil)
    }
}

extension SavedChanges {
    /// Whether a notification comes from a save in the given library.
    /// Identifiers from another store mean nothing in this one.
    nonisolated static func isFrom(_ notification: Notification, container containerID: ObjectIdentifier) -> Bool {
        guard let saved = notification.object as? ModelContext else { return false }
        return ObjectIdentifier(saved.container) == containerID
    }
}
