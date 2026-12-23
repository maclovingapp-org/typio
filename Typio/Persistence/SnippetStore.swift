import Foundation
import OSLog
import SwiftData

/// All changes to the library go through the store, which keeps persistence
/// and undo registration in one place instead of scattered through views.
///
/// Changes are saved right away rather than left to autosave, because the
/// expansion engine rebuilds its shortcut index when the library is saved.
///
/// Undo actions capture snippet ids rather than model objects, so an undo that
/// outlives its snippet (after Empty Trash, say) is a harmless no-op.
@MainActor
final class SnippetStore {
    let context: ModelContext
    weak var undoManager: UndoManager?

    private let logger = Logger(subsystem: "app.typio.Typio", category: "Store")

    init(context: ModelContext) {
        self.context = context
    }

    // MARK: - Fetching

    func snippets(withIDs ids: some Collection<UUID>) -> [Snippet] {
        guard !ids.isEmpty else { return [] }
        let ids = Array(ids)
        return fetch(FetchDescriptor<Snippet>(predicate: #Predicate { ids.contains($0.id) }))
    }

    func snippet(withID id: UUID) -> Snippet? {
        snippets(withIDs: [id]).first
    }

    func group(withID id: UUID) -> SnippetGroup? {
        var descriptor = FetchDescriptor<SnippetGroup>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return fetch(descriptor).first
    }

    func groups() -> [SnippetGroup] {
        fetch(FetchDescriptor<SnippetGroup>(sortBy: [SortDescriptor(\.sortOrder)]))
    }

    func trashedSnippets() -> [Snippet] {
        fetch(FetchDescriptor<Snippet>(predicate: #Predicate { $0.trashedAt != nil }))
    }

    // MARK: - Snippets

    /// Saved straight away so everything that follows saves (the list, the
    /// expansion index) sees it. If it's left blank, `discard` removes it when
    /// it's deselected, and `discardBlankSnippets` at the next launch.
    func createSnippet(in group: SnippetGroup?, isFavorite: Bool = false) -> Snippet {
        let snippet = Snippet(group: group, isFavorite: isFavorite)
        context.insert(snippet)
        save()
        return snippet
    }

    /// Removes snippets that were created and never touched, such as one left
    /// selected when Typio quit.
    func discardBlankSnippets() {
        let blank = fetch(FetchDescriptor<Snippet>(predicate: #Predicate {
            $0.name.isEmpty && $0.shortcut.isEmpty && $0.content.isEmpty && $0.notes.isEmpty
        }))
        guard !blank.isEmpty else { return }
        blank.forEach(context.delete)
        save()
    }

    /// Removes a snippet that was never edited. Unlike `deletePermanently`,
    /// this leaves the undo stack alone because nothing the user made is lost.
    func discard(_ snippet: Snippet) {
        context.delete(snippet)
        save()
    }

    /// Copies keep everything except the shortcut, which is left empty so the
    /// copy can't collide with the original.
    func duplicate(_ originals: [Snippet]) -> [Snippet] {
        defer { save() }
        return originals.map { original in
            let copy = Snippet(
                name: String(localized: "\(original.displayName) Copy"),
                content: original.content,
                group: original.group,
                isFavorite: original.isFavorite
            )
            copy.notes = original.notes
            copy.triggerOverrideRaw = original.triggerOverrideRaw
            copy.isEnabled = original.isEnabled
            copy.kindRaw = original.kindRaw
            context.insert(copy)
            return copy
        }
    }

    func moveToTrash(_ snippets: [Snippet]) {
        let live = snippets.filter { !$0.isInTrash }
        guard !live.isEmpty else { return }
        let now = Date.now
        live.forEach { $0.trashedAt = now }
        save()
        let ids = live.map(\.id)
        registerUndo(named: String(localized: "Move to Trash")) { store in
            store.restore(store.snippets(withIDs: ids))
        }
    }

    func restore(_ snippets: [Snippet]) {
        let trashed = snippets.filter(\.isInTrash)
        guard !trashed.isEmpty else { return }
        trashed.forEach { $0.trashedAt = nil }
        save()
        let ids = trashed.map(\.id)
        registerUndo(named: String(localized: "Restore")) { store in
            store.moveToTrash(store.snippets(withIDs: ids))
        }
    }

    /// Permanent deletion can't be undone; callers confirm with the user first.
    func deletePermanently(_ snippets: [Snippet]) {
        guard !snippets.isEmpty else { return }
        snippets.forEach(context.delete)
        undoManager?.removeAllActions(withTarget: self)
        save()
    }

    func emptyTrash() {
        deletePermanently(trashedSnippets())
    }

    func setEnabled(_ isEnabled: Bool, for snippets: [Snippet]) {
        let changed = snippets.filter { $0.isEnabled != isEnabled }
        guard !changed.isEmpty else { return }
        changed.forEach {
            $0.isEnabled = isEnabled
            $0.touch()
        }
        save()
        let ids = changed.map(\.id)
        let name = isEnabled ? String(localized: "Enable") : String(localized: "Disable")
        registerUndo(named: name) { store in
            store.setEnabled(!isEnabled, for: store.snippets(withIDs: ids))
        }
    }

    func setFavorite(_ isFavorite: Bool, for snippets: [Snippet]) {
        let changed = snippets.filter { $0.isFavorite != isFavorite }
        guard !changed.isEmpty else { return }
        changed.forEach { $0.isFavorite = isFavorite }
        save()
        let ids = changed.map(\.id)
        let name = isFavorite ? String(localized: "Add to Favorites") : String(localized: "Remove from Favorites")
        registerUndo(named: name) { store in
            store.setFavorite(!isFavorite, for: store.snippets(withIDs: ids))
        }
    }

    func move(_ snippets: [Snippet], to group: SnippetGroup?) {
        let changed = snippets.filter { $0.group?.id != group?.id }
        guard !changed.isEmpty else { return }
        let previousGroupIDs = Dictionary(changed.map { ($0.id, $0.group?.id) }, uniquingKeysWith: { first, _ in first })
        changed.forEach {
            $0.group = group
            $0.touch()
        }
        save()
        registerUndo(named: String(localized: "Move to Group")) { store in
            store.restoreGroups(previousGroupIDs)
        }
    }

    /// Undo helper for `move`: puts each snippet back in its previous group.
    private func restoreGroups(_ previousGroupIDs: [UUID: UUID?]) {
        let snippets = snippets(withIDs: previousGroupIDs.keys)
        let currentGroupIDs = Dictionary(snippets.map { ($0.id, $0.group?.id) }, uniquingKeysWith: { first, _ in first })
        for snippet in snippets {
            let previousID = previousGroupIDs[snippet.id] ?? nil
            snippet.group = previousID.flatMap(group(withID:))
            snippet.touch()
        }
        save()
        registerUndo(named: String(localized: "Move to Group")) { store in
            store.restoreGroups(currentGroupIDs)
        }
    }

    // MARK: - Groups

    func createGroup(named name: String? = nil) -> SnippetGroup {
        let existing = groups()
        let group = SnippetGroup(
            name: uniqueGroupName(name ?? String(localized: "New Group"), existing: existing),
            sortOrder: (existing.map(\.sortOrder).max() ?? -1) + 1
        )
        context.insert(group)
        save()
        return group
    }

    func rename(_ group: SnippetGroup, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != group.name else { return }
        group.name = trimmed
        group.updatedAt = .now
        save()
    }

    /// Deletes the group. Its snippets stay in the library, ungrouped.
    func delete(_ group: SnippetGroup) {
        context.delete(group)
        undoManager?.removeAllActions(withTarget: self)
        save()
    }

    func moveGroups(fromOffsets source: IndexSet, toOffset destination: Int) {
        let current = groups()
        let moving = source.map { current[$0] }
        var ordered = current.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let insertionIndex = destination - source.count { $0 < destination }
        ordered.insert(contentsOf: moving, at: insertionIndex)
        for (index, group) in ordered.enumerated() where group.sortOrder != index {
            group.sortOrder = index
        }
        save()
    }

    private func uniqueGroupName(_ base: String, existing: [SnippetGroup]) -> String {
        let names = Set(existing.map { $0.name.lowercased() })
        guard names.contains(base.lowercased()) else { return base }
        var suffix = 2
        while names.contains("\(base) \(suffix)".lowercased()) {
            suffix += 1
        }
        return "\(base) \(suffix)"
    }

    // MARK: - Saving

    func save() {
        context.saveChanges()
    }

    // MARK: - Private

    private func fetch<Model: PersistentModel>(_ descriptor: FetchDescriptor<Model>) -> [Model] {
        do {
            return try context.fetch(descriptor)
        } catch {
            logger.error("Fetch failed: \(error)")
            return []
        }
    }

    private func registerUndo(named actionName: String, _ handler: @escaping @MainActor (SnippetStore) -> Void) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self, handler: handler)
        undoManager.setActionName(actionName)
    }
}
