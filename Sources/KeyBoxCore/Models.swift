import Foundation

public enum KeyBoxInfo {
    public static let version = "1.1.0"
    public static let vaultFormatVersion = 1
    public static let indexFormatVersion = 1
    public static let aadString = "keybox.vault.v1"
}

public struct SecretEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var key: String
    public var value: String
    public var envName: String
    public var category: String
    public var tags: [String]
    public var note: String
    public var agentEnabled: Bool
    public var allowPlainRead: Bool
    public var allowedDomains: [String]
    public var requireApproval: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public var resolvedEnvName: String {
        let trimmed = envName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? key : trimmed
    }

    public init(
        id: UUID = UUID(),
        key: String,
        value: String,
        envName: String = "",
        category: String = "",
        tags: [String] = [],
        note: String = "",
        agentEnabled: Bool = false,
        allowPlainRead: Bool = false,
        allowedDomains: [String] = [],
        requireApproval: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.key = key
        self.value = value
        self.envName = envName
        self.category = category
        self.tags = tags
        self.note = note
        self.agentEnabled = agentEnabled
        self.allowPlainRead = allowPlainRead
        self.allowedDomains = allowedDomains
        self.requireApproval = requireApproval
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.key = try container.decode(String.self, forKey: .key)
        self.value = try container.decode(String.self, forKey: .value)
        self.envName = try container.decodeIfPresent(String.self, forKey: .envName) ?? ""
        self.category = try container.decodeIfPresent(String.self, forKey: .category) ?? ""
        self.tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        self.note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        self.agentEnabled = try container.decodeIfPresent(Bool.self, forKey: .agentEnabled) ?? false
        self.allowPlainRead = try container.decodeIfPresent(Bool.self, forKey: .allowPlainRead) ?? false
        self.allowedDomains = try container.decodeIfPresent([String].self, forKey: .allowedDomains) ?? []
        self.requireApproval = try container.decodeIfPresent(Bool.self, forKey: .requireApproval) ?? false
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    public func toIndexEntry() -> IndexEntry {
        IndexEntry(
            id: id,
            key: key,
            envName: envName,
            category: category,
            tags: tags,
            note: note,
            agentEnabled: agentEnabled,
            allowPlainRead: allowPlainRead,
            allowedDomains: allowedDomains,
            requireApproval: requireApproval,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

/// Metadata-only entry persisted in `index.json`. Never contains `value`.
public struct IndexEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var key: String
    public var envName: String
    public var category: String
    public var tags: [String]
    public var note: String
    public var agentEnabled: Bool
    public var allowPlainRead: Bool
    public var allowedDomains: [String]
    public var requireApproval: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public var resolvedEnvName: String {
        let trimmed = envName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? key : trimmed
    }

    public init(
        id: UUID,
        key: String,
        envName: String = "",
        category: String,
        tags: [String],
        note: String,
        agentEnabled: Bool,
        allowPlainRead: Bool = false,
        allowedDomains: [String],
        requireApproval: Bool,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.key = key
        self.envName = envName
        self.category = category
        self.tags = tags
        self.note = note
        self.agentEnabled = agentEnabled
        self.allowPlainRead = allowPlainRead
        self.allowedDomains = allowedDomains
        self.requireApproval = requireApproval
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.key = try container.decode(String.self, forKey: .key)
        self.envName = try container.decodeIfPresent(String.self, forKey: .envName) ?? ""
        self.category = try container.decodeIfPresent(String.self, forKey: .category) ?? ""
        self.tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        self.note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        self.agentEnabled = try container.decodeIfPresent(Bool.self, forKey: .agentEnabled) ?? false
        self.allowPlainRead = try container.decodeIfPresent(Bool.self, forKey: .allowPlainRead) ?? false
        self.allowedDomains = try container.decodeIfPresent([String].self, forKey: .allowedDomains) ?? []
        self.requireApproval = try container.decodeIfPresent(Bool.self, forKey: .requireApproval) ?? false
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }
}

public struct IndexFile: Codable, Equatable, Sendable {
    public var version: Int
    public var updatedAt: Date
    public var entries: [IndexEntry]

    public init(
        version: Int = KeyBoxInfo.indexFormatVersion,
        updatedAt: Date = Date(),
        entries: [IndexEntry] = []
    ) {
        self.version = version
        self.updatedAt = updatedAt
        self.entries = entries
    }
}

public struct VaultPayload: Codable, Equatable, Sendable {
    public var version: Int
    public var entries: [SecretEntry]
    public var touchIDEnabled: Bool
    public var autoLockMinutes: Int
    public var lockOnSleepOrScreenLock: Bool

    public init(
        version: Int = KeyBoxInfo.vaultFormatVersion,
        entries: [SecretEntry] = [],
        touchIDEnabled: Bool = false,
        autoLockMinutes: Int = 60,
        lockOnSleepOrScreenLock: Bool = true
    ) {
        self.version = version
        self.entries = entries
        self.touchIDEnabled = touchIDEnabled
        self.autoLockMinutes = autoLockMinutes
        self.lockOnSleepOrScreenLock = lockOnSleepOrScreenLock
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decodeIfPresent(Int.self, forKey: .version) ?? KeyBoxInfo.vaultFormatVersion
        self.entries = try container.decodeIfPresent([SecretEntry].self, forKey: .entries) ?? []
        self.touchIDEnabled = try container.decodeIfPresent(Bool.self, forKey: .touchIDEnabled) ?? false
        self.autoLockMinutes = try container.decodeIfPresent(Int.self, forKey: .autoLockMinutes) ?? 60
        self.lockOnSleepOrScreenLock = try container.decodeIfPresent(Bool.self, forKey: .lockOnSleepOrScreenLock) ?? true
    }
}

public struct AuditEvent: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var timestamp: Date
    public var action: String
    public var keys: [String]
    public var target: String
    public var allowed: Bool
    public var reason: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        action: String,
        keys: [String],
        target: String,
        allowed: Bool,
        reason: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.action = action
        self.keys = keys
        self.target = target
        self.allowed = allowed
        self.reason = reason
    }
}

public enum KeyBoxError: LocalizedError, Sendable {
    case vaultNotFound(String)
    case vaultAlreadyExists(String)
    case invalidPassword
    case corruptedVault(String)
    case cryptoFailure(String)
    case invalidKeyName(String)
    case invalidEnvName(String)
    case duplicateKeyName(String)
    case keyNotFound(String)
    case indexNotFound(String)
    case agentAccessDenied(String)
    case plainReadDenied(String)
    case overwriteProtectedKey(String)
    case domainNotAllowed(key: String, host: String)
    case insecureScheme(String)
    case invalidURL(String)
    case unknownPlaceholder(String)
    case redirectBlocked(String)
    case approvalDenied(String)
    case authenticationFailed(String)
    case keychainError(String)
    case keychainACLStale
    case nonInteractiveUnlockRequired
    case brokerError(String)
    case invalidArgument(String)
    case ioError(String)

    public var errorDescription: String? {
        switch self {
        case .vaultNotFound(let path):
            return "未找到密钥库文件：\(path)。请先打开 KeyBox.app 创建本地密钥库。"
        case .vaultAlreadyExists(let path):
            return "密钥库已存在：\(path)"
        case .invalidPassword:
            return "主密码错误，或密钥库数据无法解密。"
        case .corruptedVault(let detail):
            return "密钥库文件格式异常：\(detail)"
        case .cryptoFailure(let detail):
            return "加密操作失败：\(detail)"
        case .invalidKeyName(let key):
            return "密钥名称「\(key)」不合法。仅支持字母、数字、下划线、点号、连字符（1-128 字符）。"
        case .invalidEnvName(let name):
            return "环境变量名「\(name)」不合法。仅支持以字母或下划线开头，包含字母、数字、下划线（1-128 字符）。"
        case .duplicateKeyName(let key):
            return "密钥名称「\(key)」已存在，请使用唯一名称。"
        case .keyNotFound(let key):
            return "未找到密钥「\(key)」。"
        case .indexNotFound(let path):
            return "未找到元数据索引文件：\(path)。请先打开 KeyBox.app 创建并保存密钥库。"
        case .agentAccessDenied(let key):
            return "安全策略拒绝：密钥「\(key)」未开启「允许 Agent 盲注访问」。请在 KeyBox.app 中开启。"
        case .plainReadDenied(let key):
            return "安全策略拒绝：密钥「\(key)」未开启「允许读取明文 (get)」。请改用 keybox fetch / keybox run 盲注，或在 KeyBox.app 中为该条目开启明文读取。"
        case .overwriteProtectedKey(let key):
            return "安全策略拒绝：密钥「\(key)」未开放给 Agent，不允许通过 CLI/Agent 覆盖修改。"
        case .domainNotAllowed(let key, let host):
            return "域名白名单拒绝：密钥「\(key)」不允许发送至域名「\(host)」。请在 KeyBox.app 中配置允许的域名。"
        case .insecureScheme(let scheme):
            return "仅允许 HTTPS 请求（当前协议：\(scheme)）。本地调试可使用 --allow-http-localhost。"
        case .invalidURL(let raw):
            return "URL 无效：\(raw)"
        case .unknownPlaceholder(let name):
            return "请求中包含未授权的占位符 {{\(name)}}，请通过 --key \(name) 显式声明。"
        case .redirectBlocked(let target):
            return "已拦截跨域名或非安全重定向：\(target)"
        case .approvalDenied(let detail):
            return "用户拒绝了本次密钥访问请求：\(detail)"
        case .authenticationFailed(let detail):
            return "身份验证失败：\(detail)"
        case .keychainError(let detail):
            return "系统钥匙串操作失败：\(detail)"
        case .keychainACLStale:
            return "钥匙串访问授权已过期（通常是应用升级重新签名导致）。请在 KeyBox.app 中用主密码解锁一次以自动刷新 Touch ID 绑定。"
        case .nonInteractiveUnlockRequired:
            return "当前为非交互终端且未开启 Touch ID 解锁。请先打开并解锁 KeyBox.app，或在设置中启用 Touch ID。"
        case .brokerError(let detail):
            return "本地代理通信失败：\(detail)"
        case .invalidArgument(let detail):
            return "参数错误：\(detail)"
        case .ioError(let detail):
            return "文件读写失败：\(detail)"
        }
    }
}

public enum KeyValidator {
    private static let keyPattern = try! NSRegularExpression(pattern: "^[A-Za-z0-9_.-]{1,128}$")
    private static let envPattern = try! NSRegularExpression(pattern: "^[A-Za-z_][A-Za-z0-9_]{0,127}$")

    public static func isValidKeyName(_ name: String) -> Bool {
        let range = NSRange(name.startIndex..<name.endIndex, in: name)
        return keyPattern.firstMatch(in: name, options: [], range: range) != nil
    }

    public static func validateKeyName(_ name: String) throws {
        guard isValidKeyName(name) else {
            throw KeyBoxError.invalidKeyName(name)
        }
    }

    public static func isValidEnvName(_ name: String, allowEmpty: Bool = false) -> Bool {
        if name.isEmpty { return allowEmpty }
        let range = NSRange(name.startIndex..<name.endIndex, in: name)
        return envPattern.firstMatch(in: name, options: [], range: range) != nil
    }

    public static func validateEnvName(_ name: String, allowEmpty: Bool = true) throws {
        guard isValidEnvName(name, allowEmpty: allowEmpty) else {
            throw KeyBoxError.invalidEnvName(name)
        }
    }

    public static func normalizeTags(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    public static func normalizeDomains(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in raw {
            var trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            while trimmed.hasSuffix(".") {
                trimmed.removeLast()
            }
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}

public enum KeyBoxJSON {
    public static func makeEncoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if pretty {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        }
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
