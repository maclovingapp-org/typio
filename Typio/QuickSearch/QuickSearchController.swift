import AppKit
import SwiftData
import SwiftUI

/// Shows and hides the Quick Search panel and carries out its actions.
///
/// The panel never activates Typio, so the app you were typing in stays
/// frontmost with its caret in place, ready to receive the snippet.
@MainActor
final class QuickSearchController {
    var onEdit: ((UUID) -> Void)?

    private let context: ModelContext
    private let expansion: ExpansionService
    let model = QuickSearchModel()
    private var panel: QuickSearchPanel?
    /// The shared library index; Quick Search's results are built from it.
    private let library: LibraryIndex
    /// The library revision the results were built from. Reopening without
    /// changes reuses them and only resets the search.
    private var loadedRevision: Int?

    init(container: ModelContainer, expansion: ExpansionService, library: LibraryIndex? = nil) {
        context = container.mainContext
        self.expansion = expansion
        self.library = library ?? LibraryIndex(context: container.mainContext)
        model.onResultsChange = { [weak self] in
            guard let self, let panel, panel.isVisible else { return }
            resize(panel, keepingTop: true)
        }
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        isVisible ? close() : show()
    }

    func show() {
        let records = library.recordsIncludingUsage
        if loadedRevision == library.revision {
            model.reset()
        } else {
            model.load(records, library: library)
            loadedRevision = library.revision
        }
        let panel = panel ?? makePanel()
        self.panel = panel
        resize(panel, keepingTop: false)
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

    private var actions: QuickSearchActions {
        QuickSearchActions(
            insert: { [weak self] id in self?.insert(id) },
            copy: { [weak self] id in self?.copy(id) },
            edit: { [weak self] id in
                self?.close()
                self?.onEdit?(id)
            },
            toggleFavorite: { [weak self] id in self?.toggleFavorite(id) },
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
        guard let snippet = snippet(withID: id) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(snippet.content, forType: .string)
        close()
    }

    private func toggleFavorite(_ id: UUID) {
        guard let snippet = snippet(withID: id) else { return }
        snippet.isFavorite.toggle()
        context.saveChanges()
        model.setFavorite(snippet.isFavorite, for: id)
    }

    private func snippet(withID id: UUID) -> Snippet? {
        var descriptor = FetchDescriptor<Snippet>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    // MARK: - Panel

    private func makePanel() -> QuickSearchPanel {
        let panel = QuickSearchPanel()
        let hosting = NSHostingView(rootView: QuickSearchView(model: model, actions: actions))
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.onResignKey = { [weak self] in self?.close() }
        return panel
    }

    /// Centered horizontally on the active display, in its upper third,
    /// where the eye already is when invoking a launcher.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.main ?? NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        let top = visible.maxY - visible.height * 0.2
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: top - size.height))
    }

    /// The panel grows downward as results change, keeping its top edge still.
    private func resize(_ panel: NSPanel, keepingTop: Bool) {
        let height = QuickSearchLayout.panelHeight(resultCount: model.results.count, hasQuery: !model.query.isEmpty)
        var frame = panel.frame
        let top = frame.maxY
        frame.size = NSSize(width: QuickSearchLayout.width, height: height)
        if keepingTop { frame.origin.y = top - height }
        panel.setFrame(frame, display: true)
    }
}

/// A borderless, non-activating panel that can still take keyboard focus.
final class QuickSearchPanel: NSPanel {
    var onResignKey: (() -> Void)?

    init(accessibilityLabel: String = String(localized: "Quick Search")) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: QuickSearchLayout.width, height: 200),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        animationBehavior = .none
        setAccessibilityLabel(accessibilityLabel)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}
