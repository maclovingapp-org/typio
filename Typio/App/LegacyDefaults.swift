import Foundation

/// Typio's bundle ID was `app.typio.Typio` before it moved to Macloving
/// (`com.macloving.typio`), and preferences live under the bundle ID. The
/// first launch under the new ID copies the old preferences across once.
/// The library itself is in Application Support/Typio and didn't move.
enum LegacyDefaults {
    static let previousDomain = "app.typio.Typio"
    private static let migratedKey = "migratedFromAppTypio"

    static func migrateIfNeeded(_ defaults: UserDefaults = .standard) {
        guard !TypioModelContainer.isRunningTests,
              Bundle.main.bundleIdentifier != previousDomain,
              !defaults.bool(forKey: migratedKey)
        else { return }
        defaults.set(true, forKey: migratedKey)
        guard let previous = defaults.persistentDomain(forName: previousDomain) else { return }
        for (key, value) in previous where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }
}
