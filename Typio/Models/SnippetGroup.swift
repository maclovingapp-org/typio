import Foundation
import SwiftData

extension TypioSchemaV3 {
    @Model
    final class SnippetGroup {
        var id: UUID = UUID()
        var name: String = ""
        var sortOrder: Int = 0
        var createdAt: Date = Date.now
        var updatedAt: Date = Date.now

        /// Deleting a group keeps its snippets; they simply become ungrouped.
        /// Optional because iCloud requires it; read through `liveSnippetCount`.
        @Relationship(deleteRule: .nullify, inverse: \Snippet.group)
        var snippets: [Snippet]? = []

        init(name: String, sortOrder: Int) {
            self.name = name
            self.sortOrder = sortOrder
        }
    }
}

extension SnippetGroup {
    /// Snippets in the group that aren't in the Trash.
    var liveSnippetCount: Int {
        (snippets ?? []).count { !$0.isInTrash }
    }
}
