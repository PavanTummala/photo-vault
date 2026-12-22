import CryptoKit
import Foundation

/// AES-256-GCM encryption for every vault chunk, plus SHA-256 integrity.
///
/// Each chunk (tile, thumbnail, video, storyboard frame, manifest) is sealed
/// independently with a fresh random nonce, so chunks can be decrypted
/// individually — region viewing and search never decrypt the whole vault,
/// and damage to one chunk does not affect the rest. GCM's authentication
/// tag makes tampering detectable; the SHA-256 in the manifest is a second,
/// independent integrity check verified before originals are deleted.
enum CryptoBox {
    static func seal(_ plaintext: Data) throws -> Data {
        guard let key = KeyManager.shared.key else { throw VaultError.locked }
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else { throw VaultError.integrityFailure("seal") }
        return combined
    }

    static func open(_ ciphertext: Data) throws -> Data {
        guard let key = KeyManager.shared.key else { throw VaultError.locked }
        let box = try AES.GCM.SealedBox(combined: ciphertext)
        return try AES.GCM.open(box, using: key)
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
