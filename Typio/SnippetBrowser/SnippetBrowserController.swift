import AppKit
import SwiftData
import SwiftUI

/// Shows the snippet browser (⌥⇧Space by default) and carries out its actions.
///
/// Like Quick Search, the panel never activates Typio, so the app you were
/// typing in keeps its caret and receives the snippet on Return.
@MainActor
final class SnippetBrowserController {
    var onEdit: ((UUID) -> Void)?
    let model = SnippetBrowserModel()

    private let context: ModelContext
    private let expansion: ExpansionService
    private let library: LibraryIndex
    private var panel: QuickSearchPanel?
    /// The library revision the browser was built from; reopening without
    /// changes reuses it and only clears the filter.
    private var loadedRevision: Int?

    init(container: ModelContainer, expansion: ExpansionService, library: LibraryIndex) {
        context = container.mainContext
        self.expansion = expansion
        self.library = library
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        isVisible ? close() : show()
    }

    func show() {
        let records = library.records
        if loadedRevision == library.listRevision {
            model.reset()
        } else {
            let groups = ((try? context.fetch(FetchDescriptor<SnippetGroup>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? [])
                .map { (id: $0.id, name: $0.name) }
            model.load(records, groups: groups, library: library)
            loadedRevision = library.listRevision
        }
        let panel = panel ?? makePanel()
        self.panel = panel
        position(panel)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = reduceMotion ? 1 : 0
        panel.makeKeyAndOrderFront(nil)
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }
    }

    func close() {
        panel?.orderOut(nil)
    }

    // MARK: - Actions

    private var actions: SnippetBrowserActions {
        SnippetBrowserActions(
            insert: { [weak self] id in self?.insert(id) },
            copy: { [weak self] id in self?.copy(id) },
            edit: { [weak self] id in
                self?.close()
                self?.onEdit?(id)
            },
            dismiss: { [weak self] in self?.close() }
        )
    }

    private func insert(_ id: UUID) {
        close()
        // Give the previous app's text field a moment to become key again.
        Task { @MainActor [expansion] in
            try? await Task.sleep(for: .milliseconds(80))
            expansion.insert(snippetWithID: id)
        }
    }

    private func copy(_ id: UUID) {
        guard let record = library.records.first(where: { $0.id == id }) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(record.content, forType: .string)
        close()
    }

    // MARK: - Panel

    private func makePanel() -> QuickSearchPanel {
        let panel = QuickSearchPanel(accessibilityLabel: String(localized: "Browse Snippets"))
        let hosting = NSHostingView(rootView: SnippetBrowserView(model: model, actions: actions))
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setContentSize(NSSize(width: SnippetBrowserLayout.width, height: SnippetBrowserLayout.height))
        panel.onResignKey = { [weak self] in self?.close() }
        return panel
    }

    /// Centered on the active display, a little above the middle.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2 + visible.height * 0.05))
    }
}
