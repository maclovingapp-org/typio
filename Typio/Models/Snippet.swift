import Foundation
import SwiftData
import TypioCore

/// The kind of content a snippet holds. V1 only supports plain text; the raw
/// value is stored so richer kinds can be added without a schema change.
enum SnippetKind: String, Codable, Sendable {
    case plainText
}

extension TypioSchemaV3 {
    @Model
    final class Snippet {
        /// Stable across devices and exports. Not `.unique`: iCloud can't
        /// enforce that, so duplicates are merged by `SyncMaintenance`.
        var id: UUID = UUID()
        var name: String = ""
        var shortcut: String = ""
        var content: String = ""
        var notes: String = ""
        /// Raw `ExpansionTrigger`, or `nil` to follow the global default.
        var triggerOverrideRaw: String?
        var isEnabled: Bool = true
        var isFavorite: Bool = false
        var kindRaw: String = SnippetKind.plainText.rawValue
        var createdAt: Date = Date.now
        var updatedAt: Date = Date.now
        /// When the snippet was moved to the Trash, or `nil` if it's live.
        var trashedAt: Date?
        var usageCount: Int = 0
        var lastUsedAt: Date?
        var group: SnippetGroup?

        init(
            name: String = "",
            shortcut: String = "",
            content: String = "",
            group: SnippetGroup? = nil,
            isFavorite: Bool = false
        ) {
            self.name = name
            self.shortcut = shortcut
            self.content = content
            self.group = group
            self.isFavorite = isFavorite
        }
    }
}

extension Snippet {
    var triggerOverride: ExpansionTrigger? {
        get { triggerOverrideRaw.flatMap(ExpansionTrigger.init(rawValue:)) }
        set { triggerOverrideRaw = newValue?.rawValue }
    }

    var kind: SnippetKind {
        SnippetKind(rawValue: kindRaw) ?? .plainText
    }

    var isInTrash: Bool { trashedAt != nil }

    /// A snippet the user created but never touched. These are discarded when deselected.
    var isBlank: Bool {
        name.isEmpty && shortcut.isEmpty && content.isEmpty && notes.isEmpty
    }

    var displayName: String {
        name.isEmpty ? String(localized: "Untitled Snippet") : name
    }

    var preview: String {
        SnippetPreview.make(from: content)
    }

    func effectiveTrigger(default defaultTrigger: ExpansionTrigger) -> ExpansionTrigger {
        triggerOverride ?? defaultTrigger
    }

    func shortcutCandidate(defaultTrigger: ExpansionTrigger) -> ShortcutCandidate {
        ShortcutCandidate(
            id: id,
            name: displayName,
            shortcut: shortcut,
            trigger: effectiveTrigger(default: defaultTrigger),
            isEnabled: isEnabled
        )
    }

    func touch() {
        updatedAt = .now
    }
}
