import CryptoKit
import Foundation
import GRDB
import os
import Security

public enum VaultError: Error, LocalizedError, Sendable {
    case keychainFailure(OSStatus)
    case encryptionFailed
    case decryptionFailed

    public var errorDescription: String? {
        switch self {
        case .keychainFailure(let status):
            return "macOS Keychain operation failed (OSStatus=\(status))."
        case .encryptionFailed:
            return "Failed to encrypt credential payload."
        case .decryptionFailed:
            return "Failed to decrypt credential payload. Keychain master key may have changed."
        }
    }
}

public protocol MasterKeyProvider: Sendable {
    func loadOrCreateMasterKey() throws -> SymmetricKey
}

/// Stores a single 256-bit master key in macOS Keychain and caches it in memory per app session
/// to avoid repeated Keychain prompts during multi-account background refreshes.
public final class KeychainMasterKeyProvider: MasterKeyProvider, Sendable {
    private let service: String
    private let account: String
    private let cachedKey = OSAllocatedUnfairLock<SymmetricKey?>(initialState: nil)

    public init(
        service: String = "com.local.GoogleAccountHub.vault",
        account: String = "master-key-v1"
    ) {
        self.service = service
        self.account = account
    }

    public func loadOrCreateMasterKey() throws -> SymmetricKey {
        if let existing = cachedKey.withLock({ $0 }) {
            return existing
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, data.count == 32 {
            let key = SymmetricKey(data: data)
            cachedKey.withLock { $0 = key }
            return key
        }

        if status != errSecItemNotFound {
            throw VaultError.keychainFailure(status)
        }

        // Generate a fresh 256-bit key and store in macOS Keychain.
        let newKey = SymmetricKey(size: .bits256)
        let keyData = newKey.withUnsafeBytes { Data($0) }
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: keyData,
        ]
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw VaultError.keychainFailure(addStatus)
        }

        cachedKey.withLock { $0 = newKey }
        return newKey
    }
}

/// In-memory master key provider for automated unit tests (never touches real macOS Keychain).
public final class InMemoryMasterKeyProvider: MasterKeyProvider, Sendable {
    private let key: SymmetricKey

    public init(key: SymmetricKey = SymmetricKey(size: .bits256)) {
        self.key = key
    }

    public func loadOrCreateMasterKey() throws -> SymmetricKey {
        key
    }
}

public struct StoredOAuthToken: Codable, Sendable, Equatable, CustomDebugStringConvertible {
    public var accessToken: String
    public var refreshToken: String?
    public var idToken: String?
    public var grantedScopes: [String]
    public var expiresAt: Date

    public init(
        accessToken: String,
        refreshToken: String?,
        idToken: String?,
        grantedScopes: [String],
        expiresAt: Date
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.idToken = idToken
        self.grantedScopes = grantedScopes
        self.expiresAt = expiresAt
    }

    public var debugDescription: String {
        "<REDACTED StoredOAuthToken(hasRefreshToken: \(refreshToken != nil), expiresAt: \(expiresAt))>"
    }
}

public struct StoredOAuthClientConfig: Codable, Sendable, Equatable, CustomDebugStringConvertible {
    public var clientID: String
    public var clientSecret: String?

    public init(clientID: String, clientSecret: String?) {
        self.clientID = clientID
        self.clientSecret = clientSecret
    }

    public var debugDescription: String {
        "StoredOAuthClientConfig(clientID: \(clientID), hasSecret: \(clientSecret != nil))"
    }
}

/// Envelope-encrypted local credential vault backed by SQLite + macOS Keychain master key.
public final class CredentialVault: Sendable {
    private static let oauthClientSecretKey = "google_oauth_desktop_client"

    private let db: DatabaseManager
    private let keyProvider: any MasterKeyProvider

    public init(
        db: DatabaseManager,
        keyProvider: any MasterKeyProvider = KeychainMasterKeyProvider()
    ) {
        self.db = db
        self.keyProvider = keyProvider
    }

    public func saveToken(_ token: StoredOAuthToken, forConnectionID connectionID: String) throws {
        let plaintext = try JSONEncoder().encode(token)
        let ciphertext = try seal(plaintext)
        let record = EncryptedCredentialRecord(
            connectionID: connectionID,
            combinedCiphertext: ciphertext,
            keyVersion: 1,
            accessTokenExpiresAt: token.expiresAt,
            updatedAt: Date()
        )
        try db.writer.write { db in
            try record.save(db)
        }
    }

    public func loadToken(forConnectionID connectionID: String) throws -> StoredOAuthToken? {
        let record: EncryptedCredentialRecord? = try db.writer.read { db in
            try EncryptedCredentialRecord.fetchOne(db, key: connectionID)
        }
        guard let record else { return nil }
        let plaintext = try open(record.combinedCiphertext)
        return try JSONDecoder().decode(StoredOAuthToken.self, from: plaintext)
    }

    public func deleteToken(forConnectionID connectionID: String) throws {
        _ = try db.writer.write { db in
            try EncryptedCredentialRecord.deleteOne(db, key: connectionID)
        }
    }

    public func saveOAuthClientConfig(_ config: GoogleOAuthConfig) throws {
        let stored = StoredOAuthClientConfig(clientID: config.clientID, clientSecret: config.clientSecret)
        let plaintext = try JSONEncoder().encode(stored)
        let ciphertext = try seal(plaintext)
        let record = AppSecretRecord(
            secretKey: Self.oauthClientSecretKey,
            combinedCiphertext: ciphertext,
            keyVersion: 1,
            updatedAt: Date()
        )
        try db.writer.write { db in
            try record.save(db)
        }
    }

    public func loadOAuthClientConfig() throws -> GoogleOAuthConfig? {
        let record: AppSecretRecord? = try db.writer.read { db in
            try AppSecretRecord.fetchOne(db, key: Self.oauthClientSecretKey)
        }
        guard let record else { return nil }
        let plaintext = try open(record.combinedCiphertext)
        let stored = try JSONDecoder().decode(StoredOAuthClientConfig.self, from: plaintext)
        return GoogleOAuthConfig(clientID: stored.clientID, clientSecret: stored.clientSecret)
    }

    public func hasOAuthClientConfig() -> Bool {
        (try? db.writer.read { db in
            try AppSecretRecord.exists(db, key: Self.oauthClientSecretKey)
        }) ?? false
    }

    public func deleteOAuthClientConfig() throws {
        _ = try db.writer.write { db in
            try AppSecretRecord.deleteOne(db, key: Self.oauthClientSecretKey)
        }
    }

    private func seal(_ plaintext: Data) throws -> Data {
        let key = try keyProvider.loadOrCreateMasterKey()
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else {
            throw VaultError.encryptionFailed
        }
        return combined
    }

    private func open(_ combined: Data) throws -> Data {
        let key = try keyProvider.loadOrCreateMasterKey()
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: key)
        } catch {
            throw VaultError.decryptionFailed
        }
    }
}
