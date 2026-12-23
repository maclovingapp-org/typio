import CryptoKit
import Foundation
import Security

/// Where a sync folder's encryption key is kept on this Mac.
protocol SyncKeyStore {
    func key(forFolder folderID: UUID) -> SymmetricKey?
    func save(_ key: SymmetricKey, forFolder folderID: UUID)
    func removeKey(forFolder folderID: UUID)
}

/// The login Keychain, so the passphrase is entered once per Mac.
struct KeychainSyncKeyStore: SyncKeyStore {
    private let service = "app.typio.Typio.sync-folder-key"

    private func query(_ folderID: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: folderID.uuidString]
    }

    func key(forFolder folderID: UUID) -> SymmetricKey? {
        var query = query(folderID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return SymmetricKey(data: data)
    }

    func save(_ key: SymmetricKey, forFolder folderID: UUID) {
        removeKey(forFolder: folderID)
        var item = query(folderID)
        item[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        item[kSecAttrLabel as String] = String(localized: "Typio sync folder key")
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }

    func removeKey(forFolder folderID: UUID) {
        SecItemDelete(query(folderID) as CFDictionary)
    }
}

/// For tests: keys live only in memory.
final class MemorySyncKeyStore: SyncKeyStore {
    private var keys: [UUID: SymmetricKey] = [:]
    func key(forFolder folderID: UUID) -> SymmetricKey? { keys[folderID] }
    func save(_ key: SymmetricKey, forFolder folderID: UUID) { keys[folderID] = key }
    func removeKey(forFolder folderID: UUID) { keys[folderID] = nil }
}
