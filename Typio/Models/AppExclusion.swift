import Foundation
import SwiftData

extension TypioSchemaV3 {
    /// An app in which Typio never watches for shortcuts.
    ///
    /// Stored by bundle identifier so exclusions survive the app moving or updating.
    /// Icons are looked up at display time through `NSWorkspace`.
    @Model
    final class AppExclusion {
        var bundleIdentifier: String = ""
        var displayName: String = ""
        var createdAt: Date = Date.now

        init(bundleIdentifier: String, displayName: String) {
            self.bundleIdentifier = bundleIdentifier
            self.displayName = displayName
        }
    }
}
