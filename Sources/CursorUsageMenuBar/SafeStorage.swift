import CommonCrypto
import Foundation
import Security

enum SafeStorageSecret {
    case secret(Data)
    case missing
    case needsConsent
}

enum SafeStorageUnseal {
    case opened(String)
    case needsConsent
    case failed
}

/// Electron safeStorage / Chromium OSCrypt unwrap for Cursor 3.27+.
enum CursorSafeStorage {
    static let sealedPrefix = "cursor-safe-storage:v1:"

    private static var cachedKey: Data?
    private static let lock = NSLock()

    static let identities = [
        ("Cursor Safe Storage", "Cursor Key"),
        ("Cursor Safe Storage", "Cursor")
    ]

    static func unseal(_ stored: String, interactive: Bool) -> SafeStorageUnseal {
        guard stored.hasPrefix(sealedPrefix) else { return .failed }
        let encoded = String(stored.dropFirst(sealedPrefix.count))
        guard let blob = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
              isElectronEnvelope(blob) else {
            return .failed
        }

        lock.lock()
        let cached = cachedKey
        lock.unlock()
        if let cached, let plain = decryptJWT(blob, key: cached) {
            return .opened(plain)
        }

        var needsConsent = false
        for (service, account) in identities {
            switch KeychainPassword.read(service: service, account: account, interactive: interactive) {
            case let .secret(password):
                guard let key = deriveKey(password: password), let plain = decryptJWT(blob, key: key) else { continue }
                lock.lock()
                cachedKey = key
                lock.unlock()
                return .opened(plain)
            case .missing:
                continue
            case .needsConsent:
                needsConsent = true
            }
        }
        return needsConsent ? .needsConsent : .failed
    }

    static func deriveKey(password: Data) -> Data? {
        guard !password.isEmpty else { return nil }
        let salt = Array("saltysalt".utf8)
        var key = Data(count: kCCKeySizeAES128)
        let status: CCCryptorStatus = password.withUnsafeBytes { secret in
            salt.withUnsafeBytes { saltBytes -> CCCryptorStatus in
                key.withUnsafeMutableBytes { out -> CCCryptorStatus in
                    guard let secretBase = secret.baseAddress,
                          let saltBase = saltBytes.baseAddress,
                          let outBase = out.baseAddress else {
                        return CCCryptorStatus(kCCParamError)
                    }
                    return CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        secretBase.assumingMemoryBound(to: Int8.self),
                        password.count,
                        saltBase.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                        1003,
                        outBase.assumingMemoryBound(to: UInt8.self),
                        kCCKeySizeAES128
                    )
                }
            }
        }
        return status == kCCSuccess ? key : nil
    }

    private static func decryptJWT(_ blob: Data, key: Data) -> String? {
        guard let text = decrypt(blob: blob, key: key) else { return nil }
        return JWTClaims.decode(text) == nil ? nil : text
    }

    private static func decrypt(blob: Data, key: Data) -> String? {
        guard blob.count >= 3 + kCCBlockSizeAES128 else { return nil }
        let prefix = blob.prefix(3)
        guard prefix == Data("v10".utf8) || prefix == Data("v11".utf8) else { return nil }
        let cipher = blob.dropFirst(3)
        var iv = Data(repeating: UInt8(ascii: " "), count: kCCBlockSizeAES128)
        var output = Data(count: cipher.count + kCCBlockSizeAES128)
        var written = 0
        let status: CCCryptorStatus = key.withUnsafeBytes { keyBytes in
            iv.withUnsafeMutableBytes { ivBytes in
                cipher.withUnsafeBytes { dataBytes in
                    output.withUnsafeMutableBytes { outBytes in
                        guard let keyBase = keyBytes.baseAddress,
                              let ivBase = ivBytes.baseAddress,
                              let dataBase = dataBytes.baseAddress,
                              let outBase = outBytes.baseAddress else {
                            return CCCryptorStatus(kCCParamError)
                        }
                        return CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBase,
                            kCCKeySizeAES128,
                            ivBase,
                            dataBase,
                            cipher.count,
                            outBase,
                            outBytes.count,
                            &written
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess, written > 0, written <= output.count else { return nil }
        guard let text = String(data: output.prefix(written), encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func isElectronEnvelope(_ blob: Data) -> Bool {
        guard blob.count >= 3 + kCCBlockSizeAES128 else { return false }
        let prefix = blob.prefix(3)
        guard prefix == Data("v10".utf8) || prefix == Data("v11".utf8) else { return false }
        return (blob.count - 3).isMultiple(of: kCCBlockSizeAES128)
    }
}

enum KeychainPassword {
    static func read(service: String, account: String, interactive: Bool) -> SafeStorageSecret {
        if !interactive {
            var allowed = DarwinBoolean(true)
            SecKeychainGetUserInteractionAllowed(&allowed)
            SecKeychainSetUserInteractionAllowed(false)
            defer { SecKeychainSetUserInteractionAllowed(allowed.boolValue) }
            return copyMatching(service: service, account: account)
        }
        return copyMatching(service: service, account: account)
    }

    private static func copyMatching(service: String, account: String) -> SafeStorageSecret {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, !data.isEmpty else { return .missing }
            return .secret(data)
        case errSecItemNotFound:
            return .missing
        case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed:
            return .needsConsent
        default:
            return .missing
        }
    }
}
