import CommonCrypto
import CryptoKit
import Foundation

/// Optional passphrase protection for a sync folder.
///
/// The passphrase is stretched with PBKDF2-SHA256 into a 256-bit key, and
/// each file is sealed with AES-GCM, which also detects tampering. Only the
/// derived key is kept, in each Mac's Keychain; the passphrase itself is
/// never stored or written to the folder.
public enum SyncCrypto {
    /// Marks an encrypted file, so plain and encrypted files can be told apart.
    static let magic = Data("TYPIO-SEALED-1\n".utf8)
    /// OWASP's 2023 recommendation for PBKDF2-SHA256.
    public static let defaultIterations = 600_000
    static let acceptedIterations = 1...10_000_000
    private static let checkPhrase = Data("typio-sync-folder".utf8)

    public static func isSealed(_ data: Data) -> Bool {
        data.starts(with: magic)
    }

    /// Reads only the start of the file.
    public static func isSealed(fileAt url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: magic.count)) == magic
    }

    public static func seal(_ data: Data, with key: SymmetricKey) throws -> Data {
        guard let combined = try AES.GCM.seal(data, using: key).combined else { throw SyncError.damaged }
        return magic + combined
    }

    public static func open(_ data: Data, with key: SymmetricKey) throws -> Data {
        guard isSealed(data) else { return data }
        do {
            let box = try AES.GCM.SealedBox(combined: data.dropFirst(magic.count))
            return try AES.GCM.open(box, using: key)
        } catch {
            throw SyncError.wrongPassphrase
        }
    }

    public static func deriveKey(passphrase: String, salt: Data, iterations: Int) -> SymmetricKey {
        let password = Array(passphrase.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { saltBytes in
            password.withUnsafeBufferPointer { passwordBytes in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passwordBytes.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self) },
                    password.count,
                    saltBytes.bindMemory(to: UInt8.self).baseAddress,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(iterations),
                    &derived,
                    derived.count
                )
            }
        }
        precondition(status == kCCSuccess, "PBKDF2 failed with valid inputs")
        return SymmetricKey(data: derived)
    }

    /// Settings for a newly encrypted folder, and the key to keep.
    public static func newEncryption(passphrase: String) throws -> (SyncFolderManifest.Encryption, SymmetricKey) {
        var salt = Data(count: 16)
        let result = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard result == errSecSuccess else { throw SyncError.damaged }
        let key = deriveKey(passphrase: passphrase, salt: salt, iterations: defaultIterations)
        let check = try seal(checkPhrase, with: key)
        return (SyncFolderManifest.Encryption(iterations: defaultIterations, salt: salt, check: check), key)
    }

    /// The key for a folder, if the passphrase is right.
    public static func unlock(_ encryption: SyncFolderManifest.Encryption, passphrase: String) throws -> SymmetricKey {
        // These come from a file in the folder. Values Typio never writes would crash
        // the key derivation or keep it busy for hours.
        guard acceptedIterations.contains(encryption.iterations), (8...1_024).contains(encryption.salt.count) else {
            throw SyncError.damaged
        }
        let key = deriveKey(passphrase: passphrase, salt: encryption.salt, iterations: encryption.iterations)
        guard try isKey(key, for: encryption) else { throw SyncError.wrongPassphrase }
        return key
    }

    /// Whether a key (from the Keychain, say) still opens the folder.
    public static func isKey(_ key: SymmetricKey, for encryption: SyncFolderManifest.Encryption) throws -> Bool {
        (try? open(encryption.check, with: key)) == checkPhrase
    }
}

/// `folder.json` in a sync folder: which folder this is and how it's protected.
public struct SyncFolderManifest: Codable, Equatable, Sendable {
    public static let format = "app.typio.sync-folder"

    public var format: String
    public var version: Int
    /// Identifies the folder, so a Mac can tell when it was pointed at a different one.
    public var folderID: UUID
    public var createdAt: Date
    public var encryption: Encryption?

    public struct Encryption: Codable, Equatable, Sendable {
        public var algorithm: String
        public var iterations: Int
        public var salt: Data
        /// A known phrase sealed with the key, to check a passphrase.
        public var check: Data

        public init(iterations: Int, salt: Data, check: Data) {
            algorithm = "pbkdf2-sha256+aes-256-gcm"
            self.iterations = iterations
            self.salt = salt
            self.check = check
        }
    }

    public init(folderID: UUID = UUID(), createdAt: Date = .now, encryption: Encryption? = nil) {
        format = Self.format
        version = 1
        self.folderID = folderID
        self.createdAt = createdAt
        self.encryption = encryption
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> SyncFolderManifest {
        guard let manifest = try? JSONDecoder().decode(SyncFolderManifest.self, from: data), manifest.format == format else {
            throw SyncError.notASyncFile
        }
        return manifest
    }
}
