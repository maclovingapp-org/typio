import Foundation
import TypioCore

/// How the library syncs between Macs. One at a time: running two sync
/// systems on one library invites duplicates.
enum SyncMode: String, CaseIterable {
    case off
    case folder
    case iCloud

    static var current: SyncMode {
        get {
            if let raw = defaults.string(forKey: SettingsKey.syncMode), let mode = SyncMode(rawValue: raw) {
                return mode
            }
            // Before folder sync, iCloud was a plain switch. Only an explicit
            // "on" carries over: sync never starts without being chosen.
            let choseICloud = defaults.object(forKey: SettingsKey.iCloudSync) as? Bool == true
            return choseICloud && CloudSync.isSupportedByBuild ? .iCloud : .off
        }
        set { defaults.set(newValue.rawValue, forKey: SettingsKey.syncMode) }
    }

    /// Where sync's preferences live. Debug builds share the installed app's
    /// preferences, so sample-data sessions get their own: they must never
    /// change which folder the real Typio syncs with.
    static let defaults: UserDefaults = TypioModelContainer.usesSampleData
        ? UserDefaults(suiteName: "app.typio.Typio.sample-session") ?? .standard
        : .standard
}

/// The preferences that sync along with the library.
enum SyncedSettings {
    static var keys: [String] {
        [SettingsKey.defaultTrigger, SettingsKey.caseSensitiveShortcuts, SettingsKey.shortcutPrefix, SettingsKey.expansionSound]
            + HotKeyAction.allCases.map(\.defaultsKey)
    }

    static func value(forKey key: String, in defaults: UserDefaults) -> SyncValue {
        switch defaults.object(forKey: key) {
        case let value as String: .string(value)
        case let value as Data: .data(value)
        case let value as NSNumber where CFGetTypeID(value) == CFBooleanGetTypeID(): .bool(value.boolValue)
        case let value as NSNumber: .int(value.intValue)
        default: .none
        }
    }

    static func set(_ value: SyncValue, forKey key: String, in defaults: UserDefaults) {
        switch value {
        case .string(let string): defaults.set(string, forKey: key)
        case .data(let data): defaults.set(data, forKey: key)
        case .bool(let bool): defaults.set(bool, forKey: key)
        case .int(let int): defaults.set(int, forKey: key)
        case .none: defaults.removeObject(forKey: key)
        }
    }
}

extension SyncDevice {
    /// This Mac: a random identifier made once, and the name from Sharing settings.
    @MainActor
    static var current: SyncDevice {
        let defaults = UserDefaults.standard
        let id = defaults.string(forKey: SettingsKey.syncDeviceID).flatMap(UUID.init) ?? {
            let id = UUID()
            defaults.set(id.uuidString, forKey: SettingsKey.syncDeviceID)
            return id
        }()
        return SyncDevice(id: id, name: Host.current().localizedName ?? String(localized: "Mac"))
    }
}
