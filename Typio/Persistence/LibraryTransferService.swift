import Foundation
import SwiftData
import TypioCore

/// Converts between the library and portable exports, and resets it.
@MainActor
struct LibraryTransferService {
    let store: SnippetStore

    struct ImportSummary: Equatable {
        var importedSnippets = 0
        var skippedSnippets = 0
        var createdGroups = 0
        /// Imported snippets whose shortcut clashes with another snippet.
        var conflictingShortcuts = 0
    }

    // MARK: - Export

    /// Everything not in the Trash, or just `snippets` when given.
    func portableLibrary(for snippets: [Snippet]? = nil) -> PortableLibrary {
        let exported = (snippets ?? allSnippets()).filter { !$0.isInTrash }
        let groupIDs = Set(exported.compactMap { $0.group?.id })
        let groups = store.groups().filter { snippets == nil || groupIDs.contains($0.id) }
        return PortableLibrary(
            groups: groups.map { PortableLibrary.Group(id: $0.id, name: $0.name, sortOrder: $0.sortOrder) },
            snippets: exported.map { snippet in
                PortableLibrary.Snippet(
                    id: snippet.id, name: snippet.name, shortcut: snippet.shortcut, content: snippet.content,
                    notes: snippet.notes, groupID: snippet.group?.id, trigger: snippet.triggerOverrideRaw,
                    isEnabled: snippet.isEnabled, isFavorite: snippet.isFavorite, kind: snippet.kindRaw,
                    createdAt: snippet.createdAt, updatedAt: snippet.updatedAt
                )
            }
        )
    }

    func exportData(for snippets: [Snippet]? = nil) throws -> Data {
        try TypioExportFormat.write(portableLibrary(for: snippets))
    }

    // MARK: - Import

    /// Adds what's new. Snippets already in the library are left untouched,
    /// so importing the same file twice changes nothing.
    @discardableResult
    func importLibrary(_ library: PortableLibrary) -> ImportSummary {
        var summary = ImportSummary()
        let context = store.context

        var groupsByImportedID: [UUID: SnippetGroup] = [:]
        var existingGroups = store.groups()
        for imported in library.groups.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            let match = existingGroups.first { $0.id == imported.id }
                ?? existingGroups.first { $0.name.caseInsensitiveCompare(imported.name) == .orderedSame }
            if let match {
                groupsByImportedID[imported.id] = match
            } else {
                let group = SnippetGroup(name: imported.name, sortOrder: (existingGroups.map(\.sortOrder).max() ?? -1) + 1)
                group.id = imported.id
                context.insert(group)
                existingGroups.append(group)
                groupsByImportedID[imported.id] = group
                summary.createdGroups += 1
            }
        }

        let existingIDs = Set(allSnippets(includingTrash: true).map(\.id))
        var importedIDs: Set<UUID> = []
        for imported in library.snippets {
            guard !existingIDs.contains(imported.id), !importedIDs.contains(imported.id) else {
                summary.skippedSnippets += 1
                continue
            }
            let snippet = Snippet(
                name: imported.name,
                shortcut: imported.shortcut,
                content: imported.content,
                group: imported.groupID.flatMap { groupsByImportedID[$0] },
                isFavorite: imported.isFavorite
            )
            snippet.id = imported.id
            snippet.notes = imported.notes
            snippet.triggerOverride = imported.trigger.flatMap(ExpansionTrigger.init(rawValue:))
            snippet.isEnabled = imported.isEnabled
            snippet.kindRaw = SnippetKind(rawValue: imported.kind)?.rawValue ?? SnippetKind.plainText.rawValue
            snippet.createdAt = imported.createdAt
            snippet.updatedAt = imported.updatedAt
            context.insert(snippet)
            importedIDs.insert(imported.id)
            summary.importedSnippets += 1
        }
        store.save()

        let defaultTrigger = UserDefaults.standard.string(forKey: SettingsKey.defaultTrigger).flatMap(ExpansionTrigger.init) ?? .default
        let caseSensitive = UserDefaults.standard.object(forKey: SettingsKey.caseSensitiveShortcuts) as? Bool ?? true
        let candidates = allSnippets().map { $0.shortcutCandidate(defaultTrigger: defaultTrigger) }
        summary.conflictingShortcuts = ShortcutValidator(isCaseSensitive: caseSensitive)
            .conflictingIDs(in: candidates)
            .intersection(importedIDs)
            .count
        return summary
    }

    // MARK: - Reset

    /// Deletes every snippet, group and exclusion. Can't be undone.
    func resetLibrary() {
        // Deleting each object (rather than a batch delete) also removes
        // changes that haven't been saved yet.
        let context = store.context
        for snippet in (try? context.fetch(FetchDescriptor<Snippet>())) ?? [] { context.delete(snippet) }
        for group in (try? context.fetch(FetchDescriptor<SnippetGroup>())) ?? [] { context.delete(group) }
        for exclusion in (try? context.fetch(FetchDescriptor<AppExclusion>())) ?? [] { context.delete(exclusion) }
        store.undoManager?.removeAllActions()
        store.save()
    }

    private func allSnippets(includingTrash: Bool = false) -> [Snippet] {
        let snippets = (try? store.context.fetch(FetchDescriptor<Snippet>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        return includingTrash ? snippets : snippets.filter { !$0.isInTrash }
    }
}
