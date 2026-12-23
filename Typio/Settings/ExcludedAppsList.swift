import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Apps where Typio never expands shortcuts. Stored by bundle identifier,
/// so an exclusion survives the app being updated or moved.
struct ExcludedAppsList: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \AppExclusion.displayName) private var exclusions: [AppExclusion]
    @State private var selection: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if exclusions.isEmpty {
                Text("Shortcuts expand in every app.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
            } else {
                List(selection: $selection) {
                    ForEach(exclusions, id: \.bundleIdentifier) { exclusion in
                        ExcludedAppRow(exclusion: exclusion)
                            .tag(exclusion.bundleIdentifier)
                    }
                }
                .listStyle(.plain)
                .frame(minHeight: 88, maxHeight: 180)
                .onDeleteCommand(perform: removeSelected)
            }

            Divider()
            HStack(spacing: 0) {
                AddExcludedAppMenu(excluded: Set(exclusions.map(\.bundleIdentifier)), add: add)
                Divider().frame(height: 16)
                Button("Remove", systemImage: "minus", action: removeSelected)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .frame(width: 28, height: 24)
                    .disabled(selection.isEmpty)
                    .help("Remove the selected apps")
                Spacer()
            }
            .padding(.vertical, Spacing.xxSmall)
        }
    }

    private func add(bundleIdentifier: String, name: String) {
        guard !exclusions.contains(where: { $0.bundleIdentifier == bundleIdentifier }) else { return }
        context.insert(AppExclusion(bundleIdentifier: bundleIdentifier, displayName: name))
        context.saveChanges()
    }

    private func removeSelected() {
        for exclusion in exclusions where selection.contains(exclusion.bundleIdentifier) {
            context.delete(exclusion)
        }
        selection.removeAll()
        context.saveChanges()
    }
}

private struct ExcludedAppRow: View {
    let exclusion: AppExclusion

    var body: some View {
        HStack(spacing: Spacing.medium) {
            Image(nsImage: AppIcons.icon(forBundleIdentifier: exclusion.bundleIdentifier))
                .resizable()
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            Text(exclusion.displayName)
            Spacer()
            Text(exclusion.bundleIdentifier)
                .font(Typography.message)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, Spacing.xxSmall)
    }
}

/// "+" menu listing running apps first, then a file picker for anything else.
private struct AddExcludedAppMenu: View {
    let excluded: Set<String>
    let add: (_ bundleIdentifier: String, _ name: String) -> Void

    var body: some View {
        Menu {
            let running = runningApps
            if !running.isEmpty {
                Section("Running Apps") {
                    ForEach(running, id: \.bundleIdentifier) { app in
                        Button {
                            add(app.bundleIdentifier, app.name)
                        } label: {
                            Label {
                                Text(app.name)
                            } icon: {
                                Image(nsImage: app.icon)
                            }
                        }
                    }
                }
            }
            Button("Choose App…", action: chooseApp)
        } label: {
            Label("Add", systemImage: "plus")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 28, height: 24)
        .help("Exclude an app")
    }

    private struct RunningApp {
        let bundleIdentifier: String
        let name: String
        let icon: NSImage
    }

    private var runningApps: [RunningApp] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { app in
                guard let identifier = app.bundleIdentifier, !excluded.contains(identifier) else { return nil }
                let icon = app.icon ?? NSImage()
                icon.size = NSSize(width: 16, height: 16)
                return RunningApp(bundleIdentifier: identifier, name: app.localizedName ?? identifier, icon: icon)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        panel.prompt = String(localized: "Exclude")
        panel.message = String(localized: "Typio won’t expand shortcuts in the apps you choose.")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier else { continue }
            add(identifier, FileManager.default.displayName(atPath: url.path(percentEncoded: false)).replacingOccurrences(of: ".app", with: ""))
        }
    }
}

enum AppIcons {
    static func icon(forBundleIdentifier bundleIdentifier: String) -> NSImage {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return NSWorkspace.shared.icon(for: .application)
        }
        return NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false))
    }
}
