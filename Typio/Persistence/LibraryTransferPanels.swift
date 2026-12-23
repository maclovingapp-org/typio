import AppKit
import TypioCore
import UniformTypeIdentifiers

/// The save, open and confirmation panels around import, export and reset.
@MainActor
enum LibraryTransferPanels {
    static func exportLibrary(_ service: LibraryTransferService, snippets: [Snippet]? = nil) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = defaultFileName(selected: snippets?.count)
        panel.message = snippets == nil
            ? String(localized: "Export all your snippets and groups as a backup.")
            : String(localized: "Export the selected snippets.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try service.exportData(for: snippets).write(to: url, options: .atomic)
        } catch {
            present(title: String(localized: "Couldn’t export your snippets"),
                    message: String(localized: "Make sure you can save to that folder, then try again."))
        }
    }

    static func importLibrary(_ service: LibraryTransferService) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose a Typio export to import. Snippets you already have are left as they are.")
        panel.prompt = String(localized: "Import")
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let library = try LibraryImport.read(try Data(contentsOf: url))
            let summary = service.importLibrary(library)
            present(title: title(for: summary), message: message(for: summary))
        } catch let error as LibraryImportError {
            present(title: String(localized: "Couldn’t import this file"), message: error.errorDescription ?? "")
        } catch {
            present(title: String(localized: "Couldn’t import this file"),
                    message: String(localized: "Typio couldn’t read it. Make sure the file is still available."))
        }
    }

    /// Confirms, offers a backup, then resets. Returns whether Typio was reset.
    @discardableResult
    static func confirmReset(_ service: LibraryTransferService) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = String(localized: "Reset Typio?")
        alert.informativeText = String(localized: "All snippets, groups and excluded apps will be deleted and settings restored to their defaults. You can’t undo this.")
        alert.addButton(withTitle: String(localized: "Reset"))
        alert.addButton(withTitle: String(localized: "Export Backup…"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.first?.hasDestructiveAction = true

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            service.resetLibrary()
            if let domain = Bundle.main.bundleIdentifier {
                UserDefaults.standard.removePersistentDomain(forName: domain)
            }
            return true
        case .alertSecondButtonReturn:
            exportLibrary(service)
            return false
        default:
            return false
        }
    }

    // MARK: - Helpers

    private static func defaultFileName(selected count: Int?) -> String {
        let date = Date.now.formatted(.iso8601.year().month().day())
        if let count {
            return count == 1 ? "Typio Snippet \(date).json" : "Typio Snippets (\(count)) \(date).json"
        }
        return "Typio Export \(date).json"
    }

    private static func title(for summary: LibraryTransferService.ImportSummary) -> String {
        switch summary.importedSnippets {
        case 0: String(localized: "No new snippets")
        case 1: String(localized: "Imported 1 snippet")
        default: String(localized: "Imported \(summary.importedSnippets) snippets")
        }
    }

    private static func message(for summary: LibraryTransferService.ImportSummary) -> String {
        var sentences: [String] = []
        if summary.skippedSnippets == 1 {
            sentences.append(String(localized: "1 was already in your library and was left as it is."))
        } else if summary.skippedSnippets > 1 {
            sentences.append(String(localized: "\(summary.skippedSnippets) were already in your library and were left as they are."))
        }
        if summary.createdGroups == 1 {
            sentences.append(String(localized: "1 new group was added."))
        } else if summary.createdGroups > 1 {
            sentences.append(String(localized: "\(summary.createdGroups) new groups were added."))
        }
        if summary.conflictingShortcuts == 1 {
            sentences.append(String(localized: "1 has a shortcut that clashes with another snippet. It’s marked in the list so you can change it."))
        } else if summary.conflictingShortcuts > 1 {
            sentences.append(String(localized: "\(summary.conflictingShortcuts) have shortcuts that clash with others. They’re marked in the list so you can change them."))
        }
        return sentences.isEmpty ? String(localized: "Everything is ready to use.") : sentences.joined(separator: " ")
    }

    private static func present(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
