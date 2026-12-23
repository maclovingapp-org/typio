import SwiftData
import SwiftUI

/// The main window: the sidebar on the window's translucent material, beside one
/// rounded card that holds the top bar, the snippet list and the editor. Drawn
/// directly (no navigation split view or system toolbar) because both would pin the
/// bar to the window's edge and give the sidebar its own surface and divider.
struct LibraryView: View {
    @Bindable var model: LibraryModel

    // Snippets come from the model's library index, which follows saves
    // incrementally; a query would refetch all of them after every save.
    @Query(sort: \SnippetGroup.sortOrder) private var groups: [SnippetGroup]
    @Environment(\.undoManager) private var undoManager
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.openWindow) private var openWindow
    @SceneStorage("sidebarSelection") private var restoredSidebarSelection = SidebarItem.all.rawValue

    var body: some View {
        let card = RoundedRectangle(cornerRadius: Layout.Card.radius, style: .continuous)

        HStack(spacing: 0) {
            SidebarView(model: model, groups: groups)
                .frame(width: Layout.Sidebar.width)

            VStack(spacing: 0) {
                topBar
                HSplitView {
                    contentColumn
                        .frame(
                            minWidth: Layout.SnippetList.minWidth,
                            idealWidth: Layout.SnippetList.idealWidth,
                            maxWidth: Layout.SnippetList.maxWidth,
                            maxHeight: .infinity
                        )
                    detailColumn
                        .frame(minWidth: Layout.Editor.minWidth, idealWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor), in: card)
            .clipShape(card)
            .shadow(color: .black.opacity(Layout.Card.shadowOpacity), radius: Layout.Card.shadowRadius, y: Layout.Card.shadowY)
            .padding([.top, .trailing, .bottom], Layout.Card.margin)
        }
        .ignoresSafeArea()
        // Everything outside the card is translucent.
        .containerBackground(for: .window) { WindowMaterial() }
        .frame(minWidth: Layout.Window.minWidth, minHeight: Layout.Window.minHeight)
        .modifier(CommandStatePublisher(model: model, groups: groups))
        .onChange(of: undoManager, initial: true) { _, undoManager in
            model.store.undoManager = undoManager
        }
        .onAppear {
            restoreSidebarSelection()
            coordinator.register(openWindow: openWindow)
            coordinator.libraryWindowDidAppear()
            coordinator.showOnboardingIfNeeded(librarySize: model.library.records.count)
        }
        .onDisappear { coordinator.libraryWindowDidDisappear() }
        .onChange(of: model.sidebarSelection) { _, selection in
            if let selection { restoredSidebarSelection = selection.rawValue }
        }
        .modifier(LibraryConfirmations(model: model, groups: groups))
    }

    @ViewBuilder
    private var topBar: some View {
        if model.sidebarSelection == .stats {
            StatsTopBar(model: model)
        } else {
            SnippetTopBar(model: model, groups: groups)
        }
    }

    @ViewBuilder
    private var contentColumn: some View {
        if model.sidebarSelection == .stats {
            StatsPeriodList(model: model)
        } else {
            SnippetListView(model: model, groups: groups)
        }
    }

    @ViewBuilder
    private var detailColumn: some View {
        if model.sidebarSelection == .stats {
            StatsDetailView(model: model)
        } else {
            SnippetDetailView(model: model, groups: groups)
        }
    }

    private func restoreSidebarSelection() {
        guard let item = SidebarItem(rawValue: restoredSidebarSelection) else { return }
        if let groupID = item.groupID, !groups.contains(where: { $0.id == groupID }) { return }
        model.sidebarSelection = item
    }
}

/// Publishes menu state for the commands.
///
/// A separate modifier so that selection changes re-evaluate only this small
/// body, not the whole window, and so only the selected snippets are fetched.
private struct CommandStatePublisher: ViewModifier {
    let model: LibraryModel
    let groups: [SnippetGroup]

    func body(content: Content) -> some View {
        let state = commandState
        content
            .focusedSceneValue(\.libraryCommandState, state)
            .onChange(of: state) {
                // Let the change reach the commands first, then resync the menus.
                Task { MenuBarRefresher.refresh() }
            }
    }

    private var commandState: LibraryCommandState {
        let selected = model.store.snippets(withIDs: model.snippetSelection)
        return LibraryCommandState(
            hasSelection: !selected.isEmpty,
            isShowingTrash: model.isShowingTrash,
            allFavorite: !selected.isEmpty && selected.allSatisfy(\.isFavorite),
            allEnabled: !selected.isEmpty && selected.allSatisfy(\.isEnabled),
            groups: groups.map { .init(id: $0.id, name: $0.name) }
        )
    }
}

/// Confirmations for the few actions that can't be undone.
private struct LibraryConfirmations: ViewModifier {
    @Bindable var model: LibraryModel
    let groups: [SnippetGroup]

    func body(content: Content) -> some View {
        content
            .alert(
                deletionTitle,
                isPresented: isConfirmingDeletion,
                actions: {
                    Button("Delete", role: .destructive, action: model.confirmPermanentDeletion)
                    Button("Cancel", role: .cancel) { model.snippetsPendingDeletion = [] }
                },
                message: { Text("You can’t undo this action.") }
            )
            .alert(
                "Empty the Trash?",
                isPresented: $model.isConfirmingEmptyTrash,
                actions: {
                    Button("Empty Trash", role: .destructive, action: model.emptyTrash)
                    Button("Cancel", role: .cancel) {}
                },
                message: { Text("All snippets in the Trash will be deleted permanently. You can’t undo this action.") }
            )
            .alert(
                groupDeletionTitle,
                isPresented: isConfirmingGroupDeletion,
                actions: {
                    Button("Delete Group", role: .destructive) {
                        if let id = model.groupPendingDeletion { model.deleteGroup(withID: id) }
                    }
                    Button("Cancel", role: .cancel) { model.groupPendingDeletion = nil }
                },
                message: { Text("Its snippets won’t be deleted. They’ll stay in All Snippets.") }
            )
    }

    private var deletionTitle: String {
        let count = model.snippetsPendingDeletion.count
        return count == 1
            ? String(localized: "Delete this snippet permanently?")
            : String(localized: "Delete \(count) snippets permanently?")
    }

    private var groupDeletionTitle: String {
        let name = groups.first { $0.id == model.groupPendingDeletion }?.name ?? ""
        return String(localized: "Delete the group “\(name)”?")
    }

    private var isConfirmingDeletion: Binding<Bool> {
        Binding(
            get: { !model.snippetsPendingDeletion.isEmpty },
            set: { if !$0 { model.snippetsPendingDeletion = [] } }
        )
    }

    private var isConfirmingGroupDeletion: Binding<Bool> {
        Binding(
            get: { model.groupPendingDeletion != nil },
            set: { if !$0 { model.groupPendingDeletion = nil } }
        )
    }
}
