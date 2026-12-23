import Foundation
import MaclovingKit

/// Updates through Macloving (MaclovingKit's Sparkle, with the feed at
/// macloving.app/api/v1/apps/typio/appcast.xml).
///
/// Typio checks once a day and installs updates on its own, applying them
/// the next time it quits (set in Info.plist). Updates must be signed with
/// Typio's EdDSA key, so only genuine builds install. Debug builds and tests
/// never start the updater: no checks, no menu items.
@MainActor
final class AppUpdater {
    static let appSlug = "typio"

    /// Nil when updates are off for this build.
    let macloving: Macloving?

    init() {
        #if DEBUG
        macloving = nil
        #else
        macloving = TypioModelContainer.isRunningTests ? nil : Macloving(appSlug: Self.appSlug)
        #endif
    }
}
