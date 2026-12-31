import CommonCrypto
import CryptoKit
import Foundation
import Security

public struct EncryptedVaultEnvelope: Codable, Equatable, Sendable {
    public var version: Int
    public var kdf: String
    public var iterations: Int
    public var salt: String
    public var nonce: String
    public var ciphertext: String
    public var tag: String

    public init(
        version: Int = KeyBoxInfo.vaultFormatVersion,
        kdf: String = "pbkdf2-hmac-sha256",
        iterations: Int = CryptoEngine.defaultIterations,
        salt: String,
        nonce: String,
        ciphertext: String,
        tag: String
    ) {
        self.version = version
        self.kdf = kdf
        self.iterations = iterations
        self.salt = salt
        self.nonce = nonce
        self.ciphertext = ciphertext
        self.tag = tag
    }
}

public enum CryptoEngine {
    public static let defaultIterations = 600_000
    public static let saltLength = 32
    public static let keyLength = 32

    public static func generateSalt() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: saltLength)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw KeyBoxError.cryptoFailure("无法生成随机盐值 (status: \(status))")
        }
        return Data(bytes)
    }

    public static func deriveKey(
        password: String,
        salt: Data,
        iterations: Int = defaultIterations
    ) throws -> SymmetricKey {
        guard !password.isEmpty else {
            throw KeyBoxError.invalidPassword
        }
        guard iterations >= 1000 else {
            throw KeyBoxError.corruptedVault("KDF iterations 过低: \(iterations)")
        }

        let passwordData = Data(password.utf8)
        var derivedBytes = [UInt8](repeating: 0, count: keyLength)

        let status: Int32 = passwordData.withUnsafeBytes { passwordPtr in
            salt.withUnsafeBytes { saltPtr in
                guard let pwBase = passwordPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                      let saltBase = saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self)
                else {
                    return Int32(kCCParamError)
                }
                return CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pwBase,
                    passwordData.count,
                    saltBase,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(iterations),
                    &derivedBytes,
                    derivedBytes.count
                )
            }
        }

        guard status == kCCSuccess else {
            throw KeyBoxError.cryptoFailure("PBKDF2 密钥派生失败 (status: \(status))")
        }
        return SymmetricKey(data: Data(derivedBytes))
    }

    public static func symmetricKeyData(_ key: SymmetricKey) -> Data {
        key.withUnsafeBytes { Data($0) }
    }

    public static func encrypt(
        payload: VaultPayload,
        key: SymmetricKey,
        salt: Data,
        iterations: Int = defaultIterations
    ) throws -> Data {
        let encoder = KeyBoxJSON.makeEncoder(pretty: true)
        let plaintext: Data
        do {
            plaintext = try encoder.encode(payload)
        } catch {
            throw KeyBoxError.cryptoFailure("序列化失败：\(error.localizedDescription)")
        }

        let aad = Data(KeyBoxInfo.aadString.utf8)
        let nonce = AES.GCM.Nonce()
        let sealedBox: AES.GCM.SealedBox
        do {
            sealedBox = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: aad)
        } catch {
            throw KeyBoxError.cryptoFailure("AES-GCM 加密失败：\(error.localizedDescription)")
        }

        let envelope = EncryptedVaultEnvelope(
            version: KeyBoxInfo.vaultFormatVersion,
            kdf: "pbkdf2-hmac-sha256",
            iterations: iterations,
            salt: salt.base64EncodedString(),
            nonce: Data(sealedBox.nonce).base64EncodedString(),
            ciphertext: sealedBox.ciphertext.base64EncodedString(),
            tag: sealedBox.tag.base64EncodedString()
        )

        do {
            return try encoder.encode(envelope)
        } catch {
            throw KeyBoxError.cryptoFailure("封装加密信封失败：\(error.localizedDescription)")
        }
    }

    public static func decodeEnvelope(_ data: Data) throws -> (envelope: EncryptedVaultEnvelope, salt: Data) {
        let envelope: EncryptedVaultEnvelope
        do {
            envelope = try KeyBoxJSON.makeDecoder().decode(EncryptedVaultEnvelope.self, from: data)
        } catch {
            throw KeyBoxError.corruptedVault("无法解析 JSON 信封")
        }

        guard envelope.version == KeyBoxInfo.vaultFormatVersion else {
            throw KeyBoxError.corruptedVault("不支持的密钥库版本：\(envelope.version)")
        }
        guard envelope.kdf == "pbkdf2-hmac-sha256" else {
            throw KeyBoxError.corruptedVault("不支持的 KDF：\(envelope.kdf)")
        }
        guard let salt = Data(base64Encoded: envelope.salt), !salt.isEmpty else {
            throw KeyBoxError.corruptedVault("盐值损坏")
        }
        return (envelope, salt)
    }

    public static func decrypt(data: Data, key: SymmetricKey) throws -> VaultPayload {
        let (envelope, _) = try decodeEnvelope(data)

        guard let nonceData = Data(base64Encoded: envelope.nonce),
              let ciphertext = Data(base64Encoded: envelope.ciphertext),
              let tag = Data(base64Encoded: envelope.tag)
        else {
            throw KeyBoxError.corruptedVault("密文字段损坏")
        }

        let nonce: AES.GCM.Nonce
        let sealedBox: AES.GCM.SealedBox
        do {
            nonce = try AES.GCM.Nonce(data: nonceData)
            sealedBox = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        } catch {
            throw KeyBoxError.corruptedVault("AES-GCM 参数损坏")
        }

        let aad = Data(KeyBoxInfo.aadString.utf8)
        let plaintext: Data
        do {
            plaintext = try AES.GCM.open(sealedBox, using: key, authenticating: aad)
        } catch {
            throw KeyBoxError.invalidPassword
        }

        do {
            return try KeyBoxJSON.makeDecoder().decode(VaultPayload.self, from: plaintext)
        } catch {
            throw KeyBoxError.corruptedVault("解密成功但内容解析失败：\(error.localizedDescription)")
        }
    }

    public static func decrypt(
        data: Data,
        password: String
    ) throws -> (payload: VaultPayload, key: SymmetricKey, salt: Data, iterations: Int) {
        let (envelope, salt) = try decodeEnvelope(data)
        let key = try deriveKey(password: password, salt: salt, iterations: envelope.iterations)
        let payload = try decrypt(data: data, key: key)
        return (payload, key, salt, envelope.iterations)
    }
}
