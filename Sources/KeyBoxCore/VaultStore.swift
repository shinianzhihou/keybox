import CryptoKit
import Foundation

public final class VaultStore: @unchecked Sendable {
    public let baseDirectory: URL
    public let vaultURL: URL
    public let indexURL: URL
    public let auditURL: URL
    public let brokerSocketURL: URL

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else if let envHome = ProcessInfo.processInfo.environment["KEYBOX_HOME"],
                  !envHome.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expanded = (envHome as NSString).expandingTildeInPath
            self.baseDirectory = URL(fileURLWithPath: expanded, isDirectory: true)
        } else {
            self.baseDirectory = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".keybox", isDirectory: true)
        }

        self.vaultURL = self.baseDirectory.appendingPathComponent("vault.enc")
        self.indexURL = self.baseDirectory.appendingPathComponent("index.json")
        self.auditURL = self.baseDirectory.appendingPathComponent("audit.log")
        self.brokerSocketURL = self.baseDirectory.appendingPathComponent("broker.sock")
    }

    public var keychainAccount: String {
        let path = baseDirectory.standardizedFileURL.path
        let defaultPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".keybox", isDirectory: true)
            .standardizedFileURL.path
        if path == defaultPath {
            return "default"
        }
        let digest = SHA256.hash(data: Data(path.utf8))
        return "custom-" + digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public func ensureDirectory() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: baseDirectory.path) {
            do {
                try fm.createDirectory(
                    at: baseDirectory,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            } catch {
                throw KeyBoxError.ioError("无法创建目录 \(baseDirectory.path): \(error.localizedDescription)")
            }
        }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: baseDirectory.path)
    }

    private func setFileOwnerOnly(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func atomicWrite(_ data: Data, to url: URL) throws {
        try ensureDirectory()
        let tempURL = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).tmp.\(UUID().uuidString)")
        do {
            try data.write(to: tempURL, options: [.atomic])
            setFileOwnerOnly(tempURL)
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: url)
            }
            setFileOwnerOnly(url)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw KeyBoxError.ioError("写入文件 \(url.lastPathComponent) 失败: \(error.localizedDescription)")
        }
    }

    public func vaultExists() -> Bool {
        FileManager.default.fileExists(atPath: vaultURL.path)
    }

    public func indexExists() -> Bool {
        FileManager.default.fileExists(atPath: indexURL.path)
    }

    public func createVault(
        password: String,
        touchIDEnabled: Bool = false,
        iterations: Int = CryptoEngine.defaultIterations
    ) throws -> (payload: VaultPayload, key: SymmetricKey, salt: Data, iterations: Int) {
        guard !vaultExists() else {
            throw KeyBoxError.vaultAlreadyExists(vaultURL.path)
        }
        guard !password.isEmpty else {
            throw KeyBoxError.invalidPassword
        }

        let salt = try CryptoEngine.generateSalt()
        let key = try CryptoEngine.deriveKey(password: password, salt: salt, iterations: iterations)
        let payload = VaultPayload(
            version: KeyBoxInfo.vaultFormatVersion,
            entries: [],
            touchIDEnabled: touchIDEnabled,
            autoLockMinutes: 15
        )
        try save(payload: payload, key: key, salt: salt, iterations: iterations)
        return (payload, key, salt, iterations)
    }

    public func unlock(
        password: String
    ) throws -> (payload: VaultPayload, key: SymmetricKey, salt: Data, iterations: Int) {
        guard vaultExists() else {
            throw KeyBoxError.vaultNotFound(vaultURL.path)
        }
        let data: Data
        do {
            data = try Data(contentsOf: vaultURL)
        } catch {
            throw KeyBoxError.ioError("读取密钥库失败: \(error.localizedDescription)")
        }
        return try CryptoEngine.decrypt(data: data, password: password)
    }

    public func unlock(
        rawKey: Data
    ) throws -> (payload: VaultPayload, key: SymmetricKey, salt: Data, iterations: Int) {
        guard vaultExists() else {
            throw KeyBoxError.vaultNotFound(vaultURL.path)
        }
        guard rawKey.count == CryptoEngine.keyLength else {
            throw KeyBoxError.corruptedVault("钥匙串缓存的密钥长度无效")
        }
        let data: Data
        do {
            data = try Data(contentsOf: vaultURL)
        } catch {
            throw KeyBoxError.ioError("读取密钥库失败: \(error.localizedDescription)")
        }
        let (envelope, salt) = try CryptoEngine.decodeEnvelope(data)
        let key = SymmetricKey(data: rawKey)
        let payload = try CryptoEngine.decrypt(data: data, key: key)
        return (payload, key, salt, envelope.iterations)
    }

    public func save(
        payload: VaultPayload,
        key: SymmetricKey,
        salt: Data,
        iterations: Int
    ) throws {
        let encrypted = try CryptoEngine.encrypt(payload: payload, key: key, salt: salt, iterations: iterations)
        try atomicWrite(encrypted, to: vaultURL)

        let indexEntries = payload.entries
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { $0.toIndexEntry() }
        let indexFile = IndexFile(
            version: KeyBoxInfo.indexFormatVersion,
            updatedAt: Date(),
            entries: indexEntries
        )
        let indexData: Data
        do {
            indexData = try KeyBoxJSON.makeEncoder(pretty: true).encode(indexFile)
        } catch {
            throw KeyBoxError.ioError("序列化索引失败: \(error.localizedDescription)")
        }
        try atomicWrite(indexData, to: indexURL)
    }

    public func readIndex() throws -> IndexFile {
        guard indexExists() else {
            throw KeyBoxError.indexNotFound(indexURL.path)
        }
        do {
            let data = try Data(contentsOf: indexURL)
            return try KeyBoxJSON.makeDecoder().decode(IndexFile.self, from: data)
        } catch {
            throw KeyBoxError.ioError("读取索引文件失败: \(error.localizedDescription)")
        }
    }

    public func appendAudit(_ event: AuditEvent) {
        do {
            try ensureDirectory()
            var line = try KeyBoxJSON.makeEncoder(pretty: false).encode(event)
            line.append(0x0A) // newline

            if FileManager.default.fileExists(atPath: auditURL.path) {
                let handle = try FileHandle(forWritingTo: auditURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
            } else {
                try line.write(to: auditURL, options: [.atomic])
            }
            setFileOwnerOnly(auditURL)
        } catch {
            // Audit logging must not crash app operations.
        }
    }

    public func readAudit(limit: Int = 100) -> [AuditEvent] {
        guard FileManager.default.fileExists(atPath: auditURL.path),
              let content = try? String(contentsOf: auditURL, encoding: .utf8)
        else {
            return []
        }

        let decoder = KeyBoxJSON.makeDecoder()
        let lines = content.split(separator: "\n", omittingEmptySubsequences: true)
        var events: [AuditEvent] = []
        for line in lines.suffix(max(1, limit)) {
            if let data = line.data(using: .utf8),
               let event = try? decoder.decode(AuditEvent.self, from: data) {
                events.append(event)
            }
        }
        return events.reversed()
    }

    public func exportEncryptedBackup(to destinationURL: URL) throws {
        guard vaultExists() else {
            throw KeyBoxError.vaultNotFound(vaultURL.path)
        }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.copyItem(at: vaultURL, to: destinationURL)
            setFileOwnerOnly(destinationURL)
        } catch {
            throw KeyBoxError.ioError("导出加密备份失败: \(error.localizedDescription)")
        }
    }
}
