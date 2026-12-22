import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Owns the vault master key.
///
/// Security design:
/// - 256-bit random key generated on-device with CryptoKit; it never leaves
///   the device and is never written to disk in plaintext.
/// - Stored in the Keychain with `WhenUnlockedThisDeviceOnly` (not synced to
///   iCloud Keychain, not included in backups, unavailable while locked)
///   plus a user-presence access control, so reading it requires Face ID,
///   Touch ID, or the device passcode.
/// - All vault content is encrypted with AES-256-GCM under this key.
final class KeyManager {
    static let shared = KeyManager()
    private let service = "com.pavantummala.photovault"
    private let account = "vault-master-key"
    private(set) var key: SymmetricKey?

    var isUnlocked: Bool { key != nil }

    /// Authenticate the user, then load (or first-time create) the master key.
    func unlock(reason: String = "Unlock your photo vault") async throws {
        if key != nil { return }
        if let existing = try loadKey(reason: reason) {
            key = existing
            return
        }
        // First run: require authentication before creating the key so a
        // vault is never created silently on an unlocked, unattended phone.
        try await authenticate(reason: "Create your encrypted photo vault")
        let newKey = SymmetricKey(size: .bits256)
        try store(newKey)
        key = newKey
    }

    /// Drop the key from memory. Called on backgrounding (auto-lock).
    func lock() { key = nil }

    func authenticate(reason: String) async throws {
        let context = LAContext()
        context.localizedFallbackTitle = "Use Passcode"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            throw VaultError.authenticationUnavailable(error?.localizedDescription ?? "No biometrics or passcode set up")
        }
        let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        guard ok else { throw VaultError.authenticationFailed }
    }

    private func loadKey(reason: String) throws -> SymmetricKey? {
        let context = LAContext()
        context.localizedReason = reason
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecUseAuthenticationContext as String: context,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, data.count == 32 else { throw VaultError.keyCorrupted }
            return SymmetricKey(data: data)
        case errSecItemNotFound:
            return nil
        case errSecUserCanceled, errSecAuthFailed:
            throw VaultError.authenticationFailed
        default:
            throw VaultError.keychain(status)
        }
    }

    private func store(_ key: SymmetricKey) throws {
        var accessError: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            [.userPresence],
            &accessError
        ) else {
            throw VaultError.keychain(errSecParam)
        }
        let keyData = key.withUnsafeBytes { Data($0) }
        let attrs: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessControl as String: access,
            kSecValueData as String: keyData,
        ]
        let status = SecItemAdd(attrs as CFDictionary, nil)
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
    }
}

enum VaultError: LocalizedError {
    case authenticationUnavailable(String)
    case authenticationFailed
    case keyCorrupted
    case keychain(OSStatus)
    case locked
    case integrityFailure(String)
    case importFailed(String)

    var errorDescription: String? {
        switch self {
        case .authenticationUnavailable(let why): return "Authentication unavailable: \(why)"
        case .authenticationFailed: return "Authentication failed."
        case .keyCorrupted: return "Vault key is corrupted."
        case .keychain(let status): return "Keychain error (\(status))."
        case .locked: return "Vault is locked."
        case .integrityFailure(let name): return "Integrity check failed for \(name). The vault file may be damaged or tampered with."
        case .importFailed(let why): return "Import failed: \(why)"
        }
    }
}
