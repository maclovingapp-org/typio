import OSLog
import SwiftData

extension ModelContext {
    private static let saveLogger = Logger(subsystem: "app.typio.Typio", category: "Persistence")

    /// Saves pending changes, if there are any, and logs a failure instead of
    /// throwing. Skipping empty saves matters: every save refreshes each
    /// query in the window. A failed save keeps its changes in the context,
    /// so the next successful save still writes them.
    func saveChanges() {
        guard hasChanges else { return }
        do {
            try save()
        } catch {
            Self.saveLogger.error("Couldn't save the library: \(error)")
        }
    }
}
