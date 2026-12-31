import Foundation
import LocalAuthentication
import Security

public enum KeychainHelper {
    public static let service = "local.keybox.vaultkey"

    public static func canUseBiometrics() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    public static func authenticateWithTouchID(reason: String) throws {
        let context = LAContext()
        var evalError: NSError?
        let policy: LAPolicy = .deviceOwnerAuthentication
        guard context.canEvaluatePolicy(policy, error: &evalError) else {
            throw KeyBoxError.authenticationFailed(evalError?.localizedDescription ?? "当前设备不支持身份验证")
        }

        let semaphore = DispatchSemaphore(value: 0)
        final class AuthBox: @unchecked Sendable {
            var success = false
            var error: Error?
        }
        let box = AuthBox()

        context.evaluatePolicy(policy, localizedReason: reason) { ok, err in
            box.success = ok
            box.error = err
            semaphore.signal()
        }
        semaphore.wait()

        if !box.success {
            throw KeyBoxError.authenticationFailed(box.error?.localizedDescription ?? "用户取消了验证")
        }
    }

    public static func storeMasterKey(_ keyData: Data, account: String) throws {
        deleteMasterKey(account: account)

        // Note: Do NOT set kSecUseDataProtectionKeychain = true so ad-hoc signed binaries work reliably.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "KeyBox Local Vault Key (\(account))",
            kSecAttrSynchronizable as String: kCFBooleanFalse!,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: keyData
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeyBoxError.keychainError("写入钥匙串失败 (OSStatus: \(status))")
        }
    }

    public static func loadMasterKey(account: String, reason: String) throws -> Data {
        try authenticateWithTouchID(reason: reason)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse!,
            kSecReturnData as String: kCFBooleanTrue!,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecAuthFailed || status == errSecInteractionNotAllowed {
            throw KeyBoxError.keychainACLStale
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeyBoxError.keychainError("未能从钥匙串读取解锁密钥 (OSStatus: \(status))")
        }
        return data
    }

    public static func hasStoredKey(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse!,
            kSecReturnAttributes as String: kCFBooleanTrue!,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
    }

    public static func deleteMasterKey(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse!
        ]
        SecItemDelete(query as CFDictionary)
    }
}
