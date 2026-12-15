import Foundation
import Security

enum SimurgVaultHardwareError: Error {
    case enclaveUnavailable
    case keyNotFound
    case cryptoOperationFailed(String)
}

final class SimurgSecureEnclave {
    private static let keyTag = "com.simurg.vault.se.p256.v1".data(using: .utf8)!
    private static let algorithm: SecKeyAlgorithm = .eciesEncryptionCofactorVariableIVX963SHA256AESGCM

    private static func getOrCreatePrivateKey() throws -> SecKey {
        if let existing = fetchPrivateKey() {
            return existing
        }

        var accessError: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault,
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            [.privateKeyUsage],
            &accessError
        ) else {
            throw SimurgVaultHardwareError.enclaveUnavailable
        }

        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: keyTag,
                kSecAttrAccessControl as String: access
            ]
        ]

        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            let msg = error?.takeRetainedValue().localizedDescription ?? "Unknown SE error"
            throw SimurgVaultHardwareError.cryptoOperationFailed(msg)
        }
        return privateKey
    }

    private static func fetchPrivateKey() -> SecKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: keyTag,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecReturnRef as String: true
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let ref = item else { return nil }
        return (ref as! SecKey)
    }

    static func wrapKey(plaintext32: Data) throws -> Data {
        let privateKey = try getOrCreatePrivateKey()
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw SimurgVaultHardwareError.keyNotFound
        }
        var error: Unmanaged<CFError>?
        guard let cipherData = SecKeyCreateEncryptedData(
            publicKey,
            algorithm,
            plaintext32 as CFData,
            &error
        ) as Data? else {
            let msg = error?.takeRetainedValue().localizedDescription ?? "Wrap failed"
            throw SimurgVaultHardwareError.cryptoOperationFailed(msg)
        }
        return cipherData
    }

    static func unwrapKey(wrappedBlob: Data) throws -> Data {
        guard let privateKey = fetchPrivateKey() else {
            throw SimurgVaultHardwareError.keyNotFound
        }
        var error: Unmanaged<CFError>?
        guard let plainData = SecKeyCreateDecryptedData(
            privateKey,
            algorithm,
            wrappedBlob as CFData,
            &error
        ) as Data? else {
            let msg = error?.takeRetainedValue().localizedDescription ?? "Unwrap failed"
            throw SimurgVaultHardwareError.cryptoOperationFailed(msg)
        }
        return plainData
    }

    static func destroyHardwareKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: keyTag,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom
        ]
        SecItemDelete(query as CFDictionary)
    }
}
