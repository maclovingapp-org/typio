import SwiftData
import SwiftUI

/// Library destinations: All Snippets, Favorites, the user's groups, Stats and Trash.
struct SidebarView: View {
    @Bindable var model: LibraryModel
    let groups: [SnippetGroup]

    var body: some View {
        let counts = model.sidebarCounts()

        List(selection: $model.sidebarSelection) {
            Section {
                SidebarRow(item: .all, title: "All Snippets", systemImage: Symbol.allSnippets, count: counts.all, model: model)
                SidebarRow(item: .favorites, title: "Favorites", systemImage: Symbol.favorites, count: counts.favorites, model: model)
            }

            if !groups.isEmpty {
                Section("Groups") {
                    ForEach(groups) { group in
                        GroupRow(group: group, count: counts.byGroup[group.id, default: 0], model: model)
                    }
                    .onMove(perform: model.moveGroups)
                }
            }

            Section {
                // Not a place snippets can go, so unlike the others it takes no drops.
                SidebarLabel(title: "Stats", systemImage: Symbol.stats)
                    .tag(SidebarItem.stats)
                SidebarRow(item: .trash, title: "Trash", systemImage: Symbol.trash, count: counts.trash, model: model)
            }
        }
        .listStyle(.sidebar)
        // The row height of 28 pt; the size of the text and icons is set in the rows.
        .environment(\.sidebarRowSize, .small)
        // The window's material shows through.
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
        // Rows start below the traffic lights, and scroll away beneath this space.
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: Layout.Sidebar.trafficLightsInset)
        }
        // Let the list scroll rather than demand its full height, so the footer
        // never pushes the window's columns taller than the window.
        .frame(minHeight: 0, maxHeight: .infinity)
        .contextMenu(forSelectionType: SidebarItem.self) { items in
            SidebarContextMenu(items: items, model: model, trashCount: counts.trash)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Spacing.medium) {
                ExpansionStatusView()
                NewGroupButton(action: model.newGroup)
            }
            .padding(.top, Spacing.medium)
            .padding(.bottom, Layout.Sidebar.footerBottomInset)
        }
    }
}

private struct SidebarRow: View {
    let item: SidebarItem
    let title: LocalizedStringKey
    let systemImage: String
    let count: Int
    let model: LibraryModel

    var body: some View {
        SidebarLabel(title: title, systemImage: systemImage)
            .badge(count)
            .tag(item)
            .snippetDropTarget(item, model: model)
    }
}

/// The compact sidebar row used by the library and Settings: 13 pt label,
/// 14 pt symbol in an 18 pt column, 8 pt gap (28 pt rows come from `sidebarRowSize`).
struct SidebarLabel: View {
    let title: LocalizedStringKey
    let systemImage: String

    var body: some View {
        Label {
            Text(title)
                .font(.body)
        } icon: {
            SidebarIcon(systemImage: systemImage)
        }
    }
}

/// A sidebar icon, in a fixed frame so tall symbols don't make their rows taller.
struct SidebarIcon: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: Layout.Sidebar.iconSize))
            .frame(width: Layout.Sidebar.iconFrameWidth, height: Layout.Sidebar.iconFrameHeight)
    }
}

private struct NewGroupButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("New Group", systemImage: Symbol.newGroup)
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.large)
                .padding(.vertical, Spacing.medium)
                .floatingGlass(in: .rect(cornerRadius: Layout.Sidebar.footerRadius), interactive: true)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Spacing.large)
        .help("Create a new group")
    }
}

private struct SidebarContextMenu: View {
    let items: Set<SidebarItem>
    let model: LibraryModel
    let trashCount: Int

    var body: some View {
        if let item = items.first, items.count == 1 {
            switch item {
            case .group(let id):
                Button("Rename") { model.renamingGroupID = id }
                Button("Delete Group…", role: .destructive) { model.requestDeletion(ofGroupWithID: id) }
            case .trash:
                Button("Empty Trash…", role: .destructive) { model.isConfirmingEmptyTrash = true }
                    .disabled(trashCount == 0)
            case .all, .favorites:
                Button("New Snippet") {
                    model.sidebarSelection = item
                    model.newSnippet()
                }
            case .stats:
                EmptyView()
            }
        }
    }
}

extension View {
    /// Lets snippets be dropped onto a sidebar destination.
    func snippetDropTarget(_ item: SidebarItem, model: LibraryModel) -> some View {
        dropDestination(for: SnippetDragPayload.self, isEnabled: item != .all) { payloads, _ in
            model.drop(payloads, on: item)
        }
    }
}
