import AppKit
import Observation
import SwiftData
import TypioCore

/// UI state for the library window, plus the user-level actions that menus,
/// toolbars, context menus and keyboard shortcuts all share.
///
/// Persistence details live in `SnippetStore`; this type decides *what*
/// happens to selection and focus around each change.
@MainActor
@Observable
final class LibraryModel {
    enum EditorField: Hashable {
        case name
        case shortcut
        case content
    }

    struct EditorFocusRequest: Equatable {
        let snippetID: UUID
        let field: EditorField
    }

    let store: SnippetStore

    // MARK: - Selection

    var sidebarSelection: SidebarItem? = .all {
        didSet {
            guard sidebarSelection != oldValue else { return }
            guard sidebarSelection != nil else {
                // The sidebar always has a destination; ignore clicks on empty space.
                sidebarSelection = oldValue
                return
            }
            pinnedSnippetIDs = []
            needsInitialSelection = true
            if sidebarSelection == .stats {
                // No snippets are showing, so no command should act on any.
                snippetSelection = []
                visibleSnippetIDs = []
                searchText = ""
            }
        }
    }

    var snippetSelection: Set<UUID> = [] {
        willSet { activeDraft?.commit() }
        didSet {
            guard snippetSelection != oldValue else { return }
            pinnedSnippetIDs = snippetSelection
            discardProvisionalSnippetIfDeselected()
        }
    }

    var statsPeriod: StatsPeriod = .today

    var searchText = "" {
        didSet {
            if searchText != oldValue { pinnedSnippetIDs = [] }
        }
    }

    /// Snippets that stay visible while being edited even if they stop
    /// matching the search, so editing a name never makes it vanish mid-word.
    private(set) var pinnedSnippetIDs: Set<UUID> = []

    /// The ids currently shown in the snippet list, in display order.
    private(set) var visibleSnippetIDs: [UUID] = []

    private var needsInitialSelection = true

    /// A snippet made with New Snippet that hasn't been edited yet. If the user
    /// moves on without typing anything, it's discarded instead of left behind.
    private var provisionalSnippetID: UUID?

    /// The editor's uncommitted text. Committed before anything reads or
    /// changes the selection, so actions always see what the user typed.
    @ObservationIgnored private var activeDraft: SnippetDraft?

    // MARK: - Transient UI state

    var editorFocusRequest: EditorFocusRequest?
    private(set) var searchFocusRequest = 0
    var renamingGroupID: UUID?
    var groupPendingDeletion: UUID?
    var snippetsPendingDeletion: Set<UUID> = []
    var isConfirmingEmptyTrash = false
    var isConfirmingStatsReset = false

    /// The library as plain records, shared with Quick Search.
    let library: LibraryIndex
    let stats: TypingStatsStore

    init(store: SnippetStore, library: LibraryIndex? = nil, stats: TypingStatsStore? = nil) {
        self.store = store
        self.library = library ?? LibraryIndex(context: store.context)
        self.stats = stats ?? TypingStatsStore(context: store.context, device: SyncDevice.current.id)
    }

    // MARK: - Derived lists

    // Derived from the library index and cached per `listRevision`, so typing
    // in the search field, moving the selection or using a snippet never
    // re-sorts, re-counts or re-validates thousands of snippets.
    @ObservationIgnored private var sectionCache: (key: SectionKey, records: [SnippetRecord])?
    @ObservationIgnored private var candidateCache: (key: CandidateKey, candidates: [ShortcutCandidate])?
    @ObservationIgnored private var conflictCache: (key: ConflictKey, ids: Set<UUID>)?
    @ObservationIgnored private var countCache: (revision: Int, counts: SidebarCounts)?

    private struct SectionKey: Equatable {
        let revision: Int
        let item: SidebarItem?
        let sort: SnippetSort
        let ascending: Bool
    }

    private struct CandidateKey: Equatable {
        let revision: Int
        let defaultTrigger: ExpansionTrigger
    }

    private struct ConflictKey: Equatable {
        let candidates: CandidateKey
        let isCaseSensitive: Bool
    }

    /// The snippets in a sidebar destination, sorted.
    func sortedSection(in item: SidebarItem?, sort: SnippetSort, ascending: Bool) -> [SnippetRecord] {
        let records = library.records
        let key = SectionKey(revision: library.listRevision, item: item, sort: sort, ascending: ascending)
        if let sectionCache, sectionCache.key == key { return sectionCache.records }
        let sorted = sort.sorted(records.filter { LibraryFilter.belongs($0, to: item) }, ascending: ascending)
        sectionCache = (key, sorted)
        return sorted
    }

    /// What the list shows: a destination's snippets, sorted, filtered by search.
    func visibleRecords(in item: SidebarItem?, matching query: SearchQuery, pinned: Set<UUID>, sort: SnippetSort, ascending: Bool) -> [SnippetRecord] {
        LibraryFilter.matching(sortedSection(in: item, sort: sort, ascending: ascending), query: query, pinned: pinned, library: library)
    }

    /// Every live snippet's shortcut as plain values, for the list's conflict
    /// badges and the editor's warnings.
    func shortcutCandidates(defaultTrigger: ExpansionTrigger) -> [ShortcutCandidate] {
        let records = library.records
        let key = CandidateKey(revision: library.listRevision, defaultTrigger: defaultTrigger)
        if let candidateCache, candidateCache.key == key { return candidateCache.candidates }
        let candidates = records.filter { !$0.isInTrash }.map { $0.shortcutCandidate(defaultTrigger: defaultTrigger) }
        candidateCache = (key, candidates)
        return candidates
    }

    /// Snippets whose shortcuts clash.
    func conflictingIDs(defaultTrigger: ExpansionTrigger, isCaseSensitive: Bool) -> Set<UUID> {
        let candidates = shortcutCandidates(defaultTrigger: defaultTrigger)
        let key = ConflictKey(candidates: CandidateKey(revision: library.listRevision, defaultTrigger: defaultTrigger), isCaseSensitive: isCaseSensitive)
        if let conflictCache, conflictCache.key == key { return conflictCache.ids }
        let ids = ShortcutValidator(isCaseSensitive: isCaseSensitive).conflictingIDs(in: candidates)
        conflictCache = (key, ids)
        return ids
    }

    /// How many snippets each sidebar destination holds.
    func sidebarCounts() -> SidebarCounts {
        let records = library.records
        if let countCache, countCache.revision == library.listRevision { return countCache.counts }
        let counts = SidebarCounts(records)
        countCache = (library.listRevision, counts)
        return counts
    }

    // MARK: - Derived state

    var isShowingTrash: Bool { sidebarSelection == .trash }

    var hasSelection: Bool { !snippetSelection.isEmpty }

    /// Selected snippets in list order.
    func selectedSnippets(_ ids: Set<UUID>? = nil) -> [Snippet] {
        activeDraft?.commit()
        let ids = ids ?? snippetSelection
        let order = Dictionary(visibleSnippetIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return store.snippets(withIDs: ids).sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
    }

    func groups() -> [SnippetGroup] {
        store.groups()
    }

    /// The editing draft for `snippet`. The editor view is reused across
    /// selections, so the draft lives here and is swapped when the snippet changes.
    func draft(for snippet: Snippet) -> SnippetDraft {
        if let activeDraft, activeDraft.snippetID == snippet.id {
            return activeDraft
        }
        activeDraft?.commit()
        let draft = SnippetDraft(snippet: snippet)
        activeDraft = draft
        return draft
    }

    /// Saves the draft and forgets it, for when no single snippet is being edited.
    func endEditing() {
        activeDraft?.commit()
        activeDraft = nil
    }

    // MARK: - List coordination

    /// Called by the list whenever the visible snippets change.
    func visibleSnippetsDidChange(_ ids: [UUID]) {
        visibleSnippetIDs = ids
        let pruned = snippetSelection.intersection(ids)
        if needsInitialSelection {
            needsInitialSelection = false
            if pruned.isEmpty, let first = ids.first {
                snippetSelection = [first]
                return
            }
        }
        if pruned != snippetSelection {
            snippetSelection = pruned
        }
    }

    // MARK: - Creating

    func newSnippet() {
        var group: SnippetGroup?
        var isFavorite = false
        switch sidebarSelection {
        case .group(let id): group = store.group(withID: id)
        case .favorites: isFavorite = true
        case .trash, .stats, nil: sidebarSelection = .all
        case .all: break
        }
        searchText = ""

        let snippet = store.createSnippet(in: group, isFavorite: isFavorite)
        let previousProvisional = provisionalSnippetID
        provisionalSnippetID = snippet.id
        snippetSelection = [snippet.id]
        if let previousProvisional {
            discardIfBlank(previousProvisional)
        }
        editorFocusRequest = EditorFocusRequest(snippetID: snippet.id, field: .name)
    }

    func duplicate(_ ids: Set<UUID>? = nil) {
        guard !isShowingTrash else { return }
        let copies = store.duplicate(selectedSnippets(ids))
        guard !copies.isEmpty else { return }
        snippetSelection = Set(copies.map(\.id))
        if copies.count == 1 {
            editorFocusRequest = EditorFocusRequest(snippetID: copies[0].id, field: .shortcut)
        }
    }

    // MARK: - Trash

    /// Moves snippets to the Trash, or asks to delete them for good when already there.
    func delete(_ ids: Set<UUID>? = nil) {
        let ids = ids ?? snippetSelection
        guard !ids.isEmpty else { return }
        if isShowingTrash {
            snippetsPendingDeletion = ids
            return
        }
        let next = nextSelection(removing: ids)
        store.moveToTrash(selectedSnippets(ids))
        snippetSelection = next.map { [$0] } ?? []
    }

    func restore(_ ids: Set<UUID>? = nil) {
        let ids = ids ?? snippetSelection
        let next = nextSelection(removing: ids)
        store.restore(selectedSnippets(ids))
        snippetSelection = next.map { [$0] } ?? []
    }

    func confirmPermanentDeletion() {
        let ids = snippetsPendingDeletion
        snippetsPendingDeletion = []
        let next = nextSelection(removing: ids)
        store.deletePermanently(selectedSnippets(ids))
        snippetSelection = next.map { [$0] } ?? []
    }

    func emptyTrash() {
        store.emptyTrash()
        if isShowingTrash { snippetSelection = [] }
    }

    // MARK: - Editing state

    func setFavorite(_ isFavorite: Bool, for ids: Set<UUID>? = nil) {
        store.setFavorite(isFavorite, for: selectedSnippets(ids))
    }

    func setEnabled(_ isEnabled: Bool, for ids: Set<UUID>? = nil) {
        store.setEnabled(isEnabled, for: selectedSnippets(ids))
    }

    func move(_ ids: Set<UUID>? = nil, toGroupWithID groupID: UUID?) {
        store.move(selectedSnippets(ids), to: groupID.flatMap(store.group(withID:)))
    }

    func copyContent(of ids: Set<UUID>? = nil) {
        copyToPasteboard(selectedSnippets(ids).map(\.content).joined(separator: "\n\n"))
    }

    func copyShortcut(of ids: Set<UUID>? = nil) {
        copyToPasteboard(selectedSnippets(ids).map(\.shortcut).filter { !$0.isEmpty }.joined(separator: " "))
    }

    // MARK: - Groups

    func newGroup() {
        let group = store.createGroup()
        sidebarSelection = .group(group.id)
        renamingGroupID = group.id
    }

    func commitRename(ofGroupWithID id: UUID, to name: String) {
        if let group = store.group(withID: id) {
            store.rename(group, to: name)
        }
        if renamingGroupID == id { renamingGroupID = nil }
    }

    /// Deletes an empty group right away; asks first when it still has snippets.
    func requestDeletion(ofGroupWithID id: UUID) {
        guard let group = store.group(withID: id) else { return }
        if group.liveSnippetCount == 0 {
            deleteGroup(withID: id)
        } else {
            groupPendingDeletion = id
        }
    }

    func deleteGroup(withID id: UUID) {
        groupPendingDeletion = nil
        guard let group = store.group(withID: id) else { return }
        if sidebarSelection == .group(id) { sidebarSelection = .all }
        store.delete(group)
    }

    func moveGroups(fromOffsets source: IndexSet, toOffset destination: Int) {
        store.moveGroups(fromOffsets: source, toOffset: destination)
    }

    /// Handles snippets dragged onto a sidebar destination.
    func drop(_ payloads: [SnippetDragPayload], on item: SidebarItem) {
        let ids = Set(payloads.flatMap(\.snippetIDs))
        guard !ids.isEmpty else { return }
        switch item {
        case .group(let groupID): move(ids, toGroupWithID: groupID)
        case .favorites: setFavorite(true, for: ids)
        case .trash: delete(ids)
        case .all, .stats: break
        }
    }

    // MARK: - Focus

    func focusSearch() {
        // Stats has no search field; searching means looking through snippets.
        if sidebarSelection == .stats { sidebarSelection = .all }
        searchFocusRequest += 1
    }

    func focusEditor(for ids: Set<UUID>) {
        guard ids.count == 1, let id = ids.first else { return }
        snippetSelection = [id]
        editorFocusRequest = EditorFocusRequest(snippetID: id, field: .content)
    }

    // MARK: - Private

    private func nextSelection(removing removed: Set<UUID>) -> UUID? {
        guard let lastIndex = visibleSnippetIDs.lastIndex(where: removed.contains) else { return nil }
        if let after = visibleSnippetIDs[(lastIndex + 1)...].first(where: { !removed.contains($0) }) {
            return after
        }
        return visibleSnippetIDs[..<lastIndex].last { !removed.contains($0) }
    }

    private func discardProvisionalSnippetIfDeselected() {
        guard let id = provisionalSnippetID, !snippetSelection.contains(id) else { return }
        provisionalSnippetID = nil
        discardIfBlank(id)
    }

    private func discardIfBlank(_ id: UUID) {
        guard let snippet = store.snippet(withID: id), snippet.isBlank else { return }
        store.discard(snippet)
    }

    private func copyToPasteboard(_ string: String) {
        guard !string.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }
}
