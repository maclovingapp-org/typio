import AppKit
import Observation
import SwiftData

/// The editor's working copy of a snippet's text fields.
///
/// Typing changes the draft, not the model. The draft is committed after a
/// short pause, when the editor goes away, and before Typio quits. Writing to
/// SwiftData on every keystroke would refresh every query in the window, and
/// with thousands of snippets that makes typing feel slow.
@MainActor
@Observable
final class SnippetDraft {
    var name: String { didSet { scheduleCommit(oldValue != name) } }
    var shortcut: String { didSet { scheduleCommit(oldValue != shortcut) } }
    var notes: String { didSet { scheduleCommit(oldValue != notes) } }
    var content: String { didSet { scheduleCommit(oldValue != content) } }

    /// How long typing must pause before the draft is saved. Each save
    /// refreshes every query in the window, so it should land after a real
    /// pause rather than between words. Switching snippets and quitting
    /// still save at once.
    static let commitDelay: Duration = .seconds(1)

    @ObservationIgnored private let snippet: Snippet
    @ObservationIgnored let snippetID: UUID
    @ObservationIgnored private var pendingCommit: Task<Void, Never>?
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?
    /// The prefix filled into an empty shortcut field when editing began.
    @ObservationIgnored private var autoPrefix: String?

    /// The shortcut as it will be saved. A shortcut that is nothing but the
    /// automatic prefix counts as empty: a lone `;` would expand whenever
    /// you typed a semicolon and a space.
    var committedShortcut: String {
        if let autoPrefix, shortcut == autoPrefix { return "" }
        return shortcut
    }

    init(snippet: Snippet) {
        self.snippet = snippet
        snippetID = snippet.id
        name = snippet.name
        shortcut = snippet.shortcut
        notes = snippet.notes
        content = snippet.content
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.commit() }
        }
    }

    isolated deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
    }

    /// Writes any changed fields to the snippet now.
    func commit() {
        pendingCommit?.cancel()
        pendingCommit = nil
        guard !snippet.isDeleted else { return }

        var changed = false
        if snippet.name != name { snippet.name = name; changed = true }
        if snippet.shortcut != committedShortcut { snippet.shortcut = committedShortcut; changed = true }
        if snippet.notes != notes { snippet.notes = notes; changed = true }
        if snippet.content != content { snippet.content = content; changed = true }
        if changed {
            snippet.touch()
            // Saving lets the expansion engine pick up the edit straight away.
            snippet.modelContext?.saveChanges()
        }
    }

    /// Picks up changes made to the snippet elsewhere, such as an undo,
    /// without overwriting anything the user is still typing.
    func refresh() {
        guard pendingCommit == nil else { return }
        if name != snippet.name { name = snippet.name }
        if committedShortcut != snippet.shortcut { shortcut = snippet.shortcut }
        if notes != snippet.notes { notes = snippet.notes }
        if content != snippet.content { content = snippet.content }
        pendingCommit?.cancel()
        pendingCommit = nil
    }

    /// Starts an empty shortcut with the prefix, so you only type the rest.
    func beginShortcutEditing(prefix: String) {
        guard shortcut.isEmpty, !prefix.isEmpty else { return }
        autoPrefix = prefix
        shortcut = prefix
    }

    /// Removes the prefix again if nothing was typed after it.
    func endShortcutEditing() {
        if let autoPrefix, shortcut == autoPrefix { shortcut = "" }
        autoPrefix = nil
    }

    private func scheduleCommit(_ didChange: Bool) {
        guard didChange else { return }
        pendingCommit?.cancel()
        pendingCommit = Task { [weak self] in
            try? await Task.sleep(for: Self.commitDelay)
            guard !Task.isCancelled else { return }
            self?.commit()
        }
    }
}
