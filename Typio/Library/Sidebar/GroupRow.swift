import SwiftUI

/// A group in the sidebar. Turns into a text field while being renamed.
struct GroupRow: View {
    let group: SnippetGroup
    let count: Int
    let model: LibraryModel

    @State private var draftName = ""
    @FocusState private var isFieldFocused: Bool

    private var isRenaming: Bool { model.renamingGroupID == group.id }

    var body: some View {
        Label {
            if isRenaming {
                TextField("Group Name", text: $draftName)
                    .font(.body)
                    .focused($isFieldFocused)
                    .onSubmit(commit)
                    .onExitCommand(perform: cancel)
                    .onAppear {
                        draftName = group.name
                        isFieldFocused = true
                    }
                    .onChange(of: isFieldFocused) { _, focused in
                        if !focused { commit() }
                    }
            } else {
                Text(group.name)
                    .font(.body)
            }
        } icon: {
            SidebarIcon(systemImage: Symbol.group)
        }
        .badge(isRenaming ? 0 : count)
        .tag(SidebarItem.group(group.id))
        .snippetDropTarget(.group(group.id), model: model)
        .onChange(of: model.sidebarSelection) { _, selection in
            // Moving to another destination finishes the rename, like clicking away.
            if selection != .group(group.id) { commit() }
        }
    }

    private func commit() {
        guard isRenaming else { return }
        model.commitRename(ofGroupWithID: group.id, to: draftName)
    }

    private func cancel() {
        model.renamingGroupID = nil
    }
}
