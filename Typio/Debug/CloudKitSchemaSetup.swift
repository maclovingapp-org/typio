#if DEBUG
import CloudKit
import CoreData
import Foundation
import SwiftData

/// Creates Typio's record types in CloudKit's Development environment, from the
/// current schema, then quits:
///
///     Typio.app/Contents/MacOS/Typio -TypioUseSampleData YES -TypioInitializeCloudKitSchema YES
///
/// Debug builds use Development; this uses a throwaway store and the sample data's
/// in-memory library, so the real library is never touched. Afterwards the changes
/// still have to be deployed to Production in the CloudKit Console; see the README.
///
/// `initializeCloudKitSchema()` would be the usual way, but it allows 30 seconds and
/// saving the record zone can take longer. Instead this exports one small and one very
/// large placeholder of every model through normal mirroring, which has no such limit:
/// every field gets a value, and long values also create the fields for assets.
/// Mirroring's requests are low priority, and the system can defer them for a long
/// time, so this one run raises their priority.
enum CloudKitSchemaSetup {
    private nonisolated static let exportTimeout: TimeInterval = 300
    private nonisolated static let largeValueLength = 2_000_000

    static func runIfRequested() {
        guard UserDefaults.standard.bool(forKey: "TypioInitializeCloudKitSchema"), TypioModelContainer.usesSampleData else { return }
        DispatchQueue.global(qos: .userInitiated).async { @Sendable in run() }
    }

    private nonisolated static func run() {
        do {
            raiseOperationPriority()
            try exportPlaceholders()
            print("CloudKit schema created in Development for \(CloudSync.containerIdentifier).")
            exit(EXIT_SUCCESS)
        } catch {
            print("CloudKit schema failed: \(error)")
            exit(EXIT_FAILURE)
        }
    }

    /// Debug only: replaces `CKDatabase.add(_:)` for this short-lived process.
    private nonisolated static func raiseOperationPriority() {
        let selector = #selector(CKDatabase.add(_:))
        guard let method = class_getInstanceMethod(CKDatabase.self, selector) else { return }
        typealias Add = @convention(c) (CKDatabase, Selector, CKDatabaseOperation) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Add.self)
        let replacement: @convention(block) (CKDatabase, CKDatabaseOperation) -> Void = { database, operation in
            operation.qualityOfService = .userInitiated
            operation.configuration.qualityOfService = .userInitiated
            original(database, selector, operation)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }

    private nonisolated static func exportPlaceholders() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "TypioCloudKitSchema-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: TypioSchemaV3.models) else {
            throw CocoaError(.coreData)
        }
        let description = NSPersistentStoreDescription(url: directory.appending(path: "Schema.store"))
        description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: CloudSync.containerIdentifier)
        description.shouldAddStoreAsynchronously = false
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)

        let container = NSPersistentCloudKitContainer(name: "TypioSchema", managedObjectModel: model)
        container.persistentStoreDescriptions = [description]

        // Wait for an export that succeeds; mirroring retries by itself.
        let exported = DispatchSemaphore(value: 0)
        let observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: container,
            queue: nil
        ) { @Sendable notification in
            guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event,
                  event.endDate != nil
            else { return }
            print("CloudKit \(event.type.rawValue) finished, succeeded: \(event.succeeded), error: \(String(describing: event.error))")
            if event.type == .export, event.succeeded { exported.signal() }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }

        let context = container.newBackgroundContext()
        var saveError: Error?
        context.performAndWait {
            insertPlaceholders(into: context, model: model)
            do { try context.save() } catch { saveError = error }
        }
        if let saveError { throw saveError }

        guard exported.wait(timeout: .now() + exportTimeout) == .success else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "The export didn't finish in time."])
        }
    }

    private nonisolated static func insertPlaceholders(into context: NSManagedObjectContext, model: NSManagedObjectModel) {
        var objectsByEntity: [String: [NSManagedObject]] = [:]
        for entity in model.entities {
            guard let name = entity.name else { continue }
            objectsByEntity[name] = [false, true].map { isLarge in
                let object = NSManagedObject(entity: entity, insertInto: context)
                for (key, attribute) in entity.attributesByName {
                    object.setValue(placeholder(for: attribute, isLarge: isLarge), forKey: key)
                }
                return object
            }
        }
        for entity in model.entities {
            guard let name = entity.name else { continue }
            for (key, relationship) in entity.relationshipsByName where !relationship.isToMany {
                guard let destination = relationship.destinationEntity?.name, let target = objectsByEntity[destination]?.first else { continue }
                objectsByEntity[name]?.forEach { $0.setValue(target, forKey: key) }
            }
        }
    }

    private nonisolated static func placeholder(for attribute: NSAttributeDescription, isLarge: Bool) -> Any? {
        switch attribute.attributeType {
        case .stringAttributeType: isLarge ? String(repeating: "x", count: largeValueLength) : "x"
        case .binaryDataAttributeType: Data(count: isLarge ? largeValueLength : 1)
        case .integer16AttributeType, .integer32AttributeType, .integer64AttributeType: 1
        case .doubleAttributeType, .floatAttributeType: 1.0
        case .decimalAttributeType: NSDecimalNumber.one
        case .booleanAttributeType: true
        case .dateAttributeType: Date()
        case .UUIDAttributeType: UUID()
        case .URIAttributeType: URL(string: "https://example.com")
        default: attribute.defaultValue
        }
    }
}
#endif
