import Foundation
import OSLog
import SwiftData

/// Creates the SwiftData container that holds the user's library.
enum TypioModelContainer {
    private static let logger = Logger(subsystem: "app.typio.Typio", category: "Persistence")

    /// `~/Library/Application Support/Typio/Typio.store`
    static var storeURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Typio", directoryHint: .isDirectory)
            .appending(path: "Typio.store")
    }

    /// The outcome of opening the library at launch.
    struct LaunchResult {
        let container: ModelContainer
        /// Set when the on-disk library couldn't be opened and Typio fell back to memory.
        let failure: Error?
    }

    /// Opens the on-disk library. Debug builds can opt into throwaway sample
    /// data with `-TypioUseSampleData YES`, which never touches the real store.
    static func makeForLaunch() -> LaunchResult {
        // Unit tests host inside the app; they must never open the user's library.
        if isRunningTests {
            return LaunchResult(container: makeInMemory(), failure: nil)
        }

        #if DEBUG
        if let sampleCount = SampleData.requestedSnippetCount {
            let container = makeInMemory()
            SampleData.populate(container.mainContext, snippetCount: sampleCount)
            return LaunchResult(container: container, failure: nil)
        }
        #endif

        do {
            return LaunchResult(container: try makePersistent(), failure: nil)
        } catch {
            logger.error("Couldn't open the library at \(storeURL.path(percentEncoded: false)): \(error)")
            return LaunchResult(container: makeInMemory(), failure: error)
        }
    }

    /// True for Debug sessions with throwaway sample data, which must never
    /// touch the user's real data elsewhere (such as a sync folder).
    static var usesSampleData: Bool {
        #if DEBUG
        SampleData.requestedSnippetCount != nil
        #else
        false
        #endif
    }

    /// True when the process is hosting XCTest or Swift Testing bundles, or
    /// is a release launch check: either way the real library, sync, the
    /// keyboard tap and global shortcuts stay untouched.
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || isLaunchCheck
    }

    /// Tools/release.sh starts the finished, notarized app with this argument
    /// to prove it loads (frameworks, signature, library validation); the app
    /// quits before opening any window.
    static let isLaunchCheck = CommandLine.arguments.contains("--typio-launch-check")

    static func makePersistent() throws -> ModelContainer {
        let directory = storeURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        backUpBeforeUpgrade()
        if CloudSync.isActive {
            do {
                return try makePersistent(cloudKitDatabase: .private(CloudSync.containerIdentifier))
            } catch {
                // Never lose access to the library over sync: open it locally instead.
                logger.error("Couldn't open the library with iCloud sync, opening it locally: \(error)")
            }
        }
        return try makePersistent(cloudKitDatabase: .none)
    }

    private static func makePersistent(cloudKitDatabase: ModelConfiguration.CloudKitDatabase) throws -> ModelContainer {
        let configuration = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: cloudKitDatabase)
        return try ModelContainer(for: schema, migrationPlan: TypioMigrationPlan.self, configurations: configuration)
    }

    /// The schema version the library on disk was last opened with.
    private static let openedSchemaVersionKey = "libraryOpenedSchemaVersion"

    /// Copies the library aside once before it's opened by a newer schema, so
    /// an upgrade can always be undone by hand. Kept in `Backups/` next to it.
    private static func backUpBeforeUpgrade() {
        let current = TypioSchemaV3.versionIdentifier.major
        let defaults = UserDefaults.standard
        let previous = defaults.integer(forKey: openedSchemaVersionKey)
        defer { defaults.set(current, forKey: openedSchemaVersionKey) }
        guard previous < current, FileManager.default.fileExists(atPath: storeURL.path(percentEncoded: false)) else { return }

        let backup = storeURL.deletingLastPathComponent()
            .appending(path: "Backups", directoryHint: .isDirectory)
            .appending(path: "Before schema \(current) – \(Date.now.formatted(.iso8601.year().month().day()))", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
            for suffix in ["", "-wal", "-shm"] {
                let file = URL(filePath: storeURL.path(percentEncoded: false) + suffix)
                guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { continue }
                try FileManager.default.copyItem(at: file, to: backup.appending(path: file.lastPathComponent))
            }
            logger.info("Backed up the library before upgrading it to schema \(current)")
        } catch {
            logger.error("Couldn't back up the library before upgrading: \(error)")
        }
    }

    /// An empty in-memory container, for previews, tests and recovery.
    static func makeInMemory() -> ModelContainer {
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: configuration)
        } catch {
            // An in-memory store only fails if the schema itself is invalid — a programming error.
            fatalError("Couldn't create an in-memory store: \(error)")
        }
    }

    private static var schema: Schema {
        Schema(versionedSchema: TypioSchemaV3.self)
    }
}
