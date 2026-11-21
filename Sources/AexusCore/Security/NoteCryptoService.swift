import Foundation
import CryptoKit
import CommonCrypto
import LocalAuthentication
import Security

/// Errors produced by note encryption, decryption, and password management.
public enum CryptoError: Error, LocalizedError, Sendable {
    case invalidPassword
    case masterPasswordNotSet
    case masterPasswordAlreadySet
    case keyDerivationFailed(Int32)
    case randomGenerationFailed(OSStatus)
    case corruptedPayload
    case decryptionFailed
    case biometricsUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidPassword: return "Incorrect password."
        case .masterPasswordNotSet: return "No master password has been configured."
        case .masterPasswordAlreadySet: return "Master password is already configured."
        case .keyDerivationFailed(let status): return "PBKDF2 key derivation failed (\(status))."
        case .randomGenerationFailed(let status): return "Secure random byte generation failed (\(status))."
        case .corruptedPayload: return "Encrypted note payload is corrupted."
        case .decryptionFailed: return "Failed to decrypt note with the provided password."
        case .biometricsUnavailable: return "Touch ID or biometric authentication is unavailable."
        }
    }
}

/// Provides AES-GCM-256 encryption with PBKDF2-HMAC-SHA256 (100,000 rounds), Touch ID, and Keychain helpers.
public final class NoteCryptoService: @unchecked Sendable {
    public static let pbkdf2Iterations: UInt32 = 100_000
    public static let saltByteCount: Int = 16
    public static let keyByteCount: Int = 32

    internal enum MetadataKey {
        static let salt = "master_password_salt"
        static let verifier = "master_password_verifier"
        static let hint = "master_password_hint"
    }

    private let database: DatabaseManager?
    private let keychainService: String
    private let lock = NSLock()
    private var memoryStore: [String: Data] = [:]
    private var fallbackKeychainStore: [String: Data] = [:]

    public init(database: DatabaseManager? = nil, keychainService: String = "com.aexus.notes.lock") {
        self.database = database
        self.keychainService = keychainService
    }

    /// Indicates whether a master password has been configured.
    public func hasMasterPassword() -> Bool {
        (try? readStoreValue(forKey: MetadataKey.verifier)) != nil
    }

    /// Optional hint saved with the master password.
    public func passwordHint() -> String? {
        guard let data = try? readStoreValue(forKey: MetadataKey.hint) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Configures a new master password (or replaces if none is set).
    public func setMasterPassword(_ password: String, hint: String? = nil) throws {
        guard !password.isEmpty else {
            throw CryptoError.invalidPassword
        }
        let salt = try Self.generateRandomBytes(count: Self.saltByteCount)
        let verifier = try Self.computeVerifier(password: password, salt: salt)
        try writeStoreValue(salt, forKey: MetadataKey.salt)
        try writeStoreValue(verifier, forKey: MetadataKey.verifier)
        if let hint, !hint.isEmpty {
            try writeStoreValue(Data(hint.utf8), forKey: MetadataKey.hint)
        } else {
            try writeStoreValue(nil, forKey: MetadataKey.hint)
        }
    }

    /// Updates the master password after verifying the existing password.
    public func changeMasterPassword(old: String, new: String, hint: String? = nil) throws {
        guard hasMasterPassword() else {
            throw CryptoError.masterPasswordNotSet
        }
        guard verifyMasterPassword(old) else {
            throw CryptoError.invalidPassword
        }
        try setMasterPassword(new, hint: hint)
    }

    /// Verifies a candidate password against the stored PBKDF2 verifier.
    public func verifyMasterPassword(_ password: String) -> Bool {
        guard let salt = try? readStoreValue(forKey: MetadataKey.salt),
              let expectedVerifier = try? readStoreValue(forKey: MetadataKey.verifier),
              let candidateVerifier = try? Self.computeVerifier(password: password, salt: salt) else {
            return false
        }
        return Self.constantTimeEqual(expectedVerifier, candidateVerifier)
    }

    /// Encrypts a `NoteDocument` with a fresh 16-byte random salt and AES-GCM-256.
    /// Payload layout: `[16-byte salt][AES.GCM combined nonce + ciphertext + tag]`.
    public func encrypt(document: NoteDocument, password: String) throws -> Data {
        guard !password.isEmpty else {
            throw CryptoError.invalidPassword
        }
        let encoder = JSONEncoder()
        let plaintext = try encoder.encode(document)
        let salt = try Self.generateRandomBytes(count: Self.saltByteCount)
        let key = try Self.deriveKey(password: password, salt: salt)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else {
            throw CryptoError.corruptedPayload
        }
        var result = Data(capacity: salt.count + combined.count)
        result.append(salt)
        result.append(combined)
        return result
    }

    /// Decrypts a payload produced by `encrypt(document:password:)`.
    public func decrypt(payload: Data, password: String) throws -> NoteDocument {
        guard payload.count > Self.saltByteCount + 12 else {
            throw CryptoError.corruptedPayload
        }
        let salt = payload.prefix(Self.saltByteCount)
        let combined = payload.dropFirst(Self.saltByteCount)
        let key = try Self.deriveKey(password: password, salt: Data(salt))
        do {
            let box = try AES.GCM.SealedBox(combined: Data(combined))
            let plaintext = try AES.GCM.open(box, using: key)
            return try JSONDecoder().decode(NoteDocument.self, from: plaintext)
        } catch {
            throw CryptoError.decryptionFailed
        }
    }

    /// Extracts the 16-byte salt prefix from an encrypted payload for column storage.
    public func extractSalt(from payload: Data) -> Data? {
        guard payload.count >= Self.saltByteCount else { return nil }
        return Data(payload.prefix(Self.saltByteCount))
    }

    /// Prompts Touch ID / local authentication when available on macOS.
    public func authenticateWithBiometrics(reason: String) async -> Bool {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authError) else {
            return false
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }

    /// Saves a secret (such as a biometric-unlocked master key) to Keychain with headless in-memory fallback.
    public func storeKeychainSecret(_ secret: String, account: String = "master") {
        let data = Data(secret.utf8)
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(baseQuery as CFDictionary)
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        lock.lock()
        defer { lock.unlock() }
        if status == errSecSuccess {
            fallbackKeychainStore[account] = data
        } else {
            fallbackKeychainStore[account] = data
        }
    }

    /// Reads a previously stored secret from Keychain (or headless fallback).
    public func loadKeychainSecret(account: String = "master") -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8) {
            return value
        }
        lock.lock()
        defer { lock.unlock() }
        return fallbackKeychainStore[account].flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Clears a secret from Keychain and fallback memory.
    public func clearKeychainSecret(account: String = "master") {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        lock.lock()
        fallbackKeychainStore.removeValue(forKey: account)
        lock.unlock()
    }

    // MARK: - Key Derivation & Helpers

    public static func generateRandomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw CryptoError.randomGenerationFailed(status)
        }
        return Data(bytes)
    }

    public static func deriveKey(password: String, salt: Data) throws -> SymmetricKey {
        let passwordData = Array(password.utf8)
        var derivedBytes = [UInt8](repeating: 0, count: keyByteCount)
        let status: Int32 = passwordData.withUnsafeBufferPointer { passwordBuffer in
            let passPtr = passwordBuffer.baseAddress?.withMemoryRebound(to: Int8.self, capacity: passwordData.count) { $0 }
            return salt.withUnsafeBytes { saltRawBuffer in
                let saltPtr = saltRawBuffer.bindMemory(to: UInt8.self).baseAddress
                return CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passPtr,
                    passwordData.count,
                    saltPtr,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    pbkdf2Iterations,
                    &derivedBytes,
                    keyByteCount
                )
            }
        }
        guard status == kCCSuccess else {
            throw CryptoError.keyDerivationFailed(status)
        }
        return SymmetricKey(data: Data(derivedBytes))
    }

    public static func computeVerifier(password: String, salt: Data) throws -> Data {
        let key = try deriveKey(password: password, salt: salt)
        let keyData = key.withUnsafeBytes { Data($0) }
        var input = Data("AexusNotes-Verifier-v1:".utf8)
        input.append(keyData)
        return Data(SHA256.hash(data: input))
    }

    internal func prepareMasterPasswordRecords(
        password: String,
        hint: String?
    ) throws -> (salt: Data, verifier: Data, hintData: Data?) {
        guard !password.isEmpty else {
            throw CryptoError.invalidPassword
        }
        let salt = try Self.generateRandomBytes(count: Self.saltByteCount)
        let verifier = try Self.computeVerifier(password: password, salt: salt)
        let hintData: Data? = hint.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
        return (salt, verifier, hintData)
    }

    internal func syncInMemoryMasterPassword(salt: Data, verifier: Data, hintData: Data?) {
        guard database == nil else { return }
        lock.lock()
        defer { lock.unlock() }
        memoryStore[MetadataKey.salt] = salt
        memoryStore[MetadataKey.verifier] = verifier
        memoryStore[MetadataKey.hint] = hintData
    }

    private static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            diff |= (a ^ b)
        }
        return diff == 0
    }

    private func readStoreValue(forKey key: String) throws -> Data? {
        if let database {
            return try database.metadataValue(forKey: key)
        }
        lock.lock()
        defer { lock.unlock() }
        return memoryStore[key]
    }

    private func writeStoreValue(_ value: Data?, forKey key: String) throws {
        if let database {
            try database.setMetadataValue(value, forKey: key)
            return
        }
        lock.lock()
        defer { lock.unlock() }
        memoryStore[key] = value
    }
}
