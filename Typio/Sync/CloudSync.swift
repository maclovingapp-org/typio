import AppKit
import CloudKit
import Security

/// Whether the library syncs through the user's private iCloud database.
///
/// Sync needs a build signed with the iCloud entitlement (see
/// `Config/Typio.entitlements`). Ad-hoc builds don't have it, so they
/// quietly stay local and Settings explains why. The choice is made once at
/// launch because SwiftData can't switch a store between local and iCloud
/// while it's open.
enum CloudSync {
    nonisolated static let containerIdentifier = "iCloud.com.macloving.typio"

    /// Whether this copy of Typio is signed to use Typio's iCloud container.
    static let isSupportedByBuild: Bool = {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil),
              let containers = value as? [String]
        else { return false }
        return containers.contains(containerIdentifier)
    }()

    /// The user's preference, one of the sync modes. On by default wherever
    /// it's possible, unless folder sync was chosen.
    static var isEnabledByUser: Bool {
        SyncMode.current == .iCloud
    }

    /// Whether the library opened at launch is syncing.
    static let isActive = isSupportedByBuild && isEnabledByUser && !TypioModelContainer.isRunningTests

    /// Whether an iCloud account is signed in and usable.
    static func accountStatus() async -> CKAccountStatus {
        guard isSupportedByBuild else { return .couldNotDetermine }
        return (try? await CKContainer(identifier: containerIdentifier).accountStatus()) ?? .couldNotDetermine
    }

    /// Quits and reopens Typio, so a change to the sync setting takes effect.
    @MainActor
    static func relaunch() {
        let path = Bundle.main.bundleURL.path(percentEncoded: false)
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        // Wait for this instance to quit so two copies never share the store.
        process.arguments = ["-c", "while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$0\"", path]
        try? process.run()
        NSApp.terminate(nil)
    }
}
