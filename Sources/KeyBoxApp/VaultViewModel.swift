import AppKit
import CryptoKit
import Foundation
import KeyBoxCore
import SwiftUI

enum SidebarSelection: Hashable {
    case all
    case agentEnabled
    case category(String)
    case tag(String)
}

struct ApprovalRequest: Identifiable {
    let id = UUID()
    let action: String
    let keys: [String]
    let target: String
    let continuation: CheckedContinuation<Bool, Never>
}

@MainActor
final class VaultViewModel: ObservableObject {
    let store: VaultStore

    @Published var isUnlocked = false
    @Published var isBusy = false
    @Published var vaultExists = false
    @Published var entries: [SecretEntry] = []
    @Published var touchIDEnabled = false
    @Published var autoLockMinutes = 60
    @Published var lockOnSleepOrScreenLock = true

    @Published var selection: SidebarSelection = .all
    @Published var searchText = ""
    @Published var selectedEntryID: UUID?
    @Published var draftNewEntry: SecretEntry?

    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published var showSettingsSheet = false
    @Published var showDotEnvSheet = false
    @Published var showImportEnvSheet = false
    @Published var showBatchManageSheet = false
    @Published var showAgentIntegrationSheet = false
    @Published var pendingApproval: ApprovalRequest?
    @Published var auditEvents: [AuditEvent] = []

    private var masterKey: SymmetricKey?
    private var salt: Data?
    private var iterations: Int = CryptoEngine.defaultIterations
    private var brokerServer: BrokerServer?
    private var approvalQueue: [ApprovalRequest] = []
    private var clipboardClearWorkItem: DispatchWorkItem?
    private var autoLockTask: Task<Void, Never>?
    private var sleepObserver: NSObjectProtocol?
    private var screenLockObserver: NSObjectProtocol?

    init(store: VaultStore = VaultStore()) {
        self.store = store
        self.vaultExists = store.vaultExists()
        self.auditEvents = store.readAudit(limit: 200)
        installSystemLockObservers()
    }

    private func installSystemLockObservers() {
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isUnlocked, self.lockOnSleepOrScreenLock else { return }
                self.lock()
            }
        }
        screenLockObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isUnlocked, self.lockOnSleepOrScreenLock else { return }
                self.lock()
            }
        }
    }

    deinit {
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
        }
        if let screenLockObserver {
            DistributedNotificationCenter.default().removeObserver(screenLockObserver)
        }
    }

    var canUseTouchID: Bool {
        KeychainHelper.canUseBiometrics()
    }

    var hasStoredTouchIDKey: Bool {
        KeychainHelper.hasStoredKey(account: store.keychainAccount)
    }

    var categories: [(name: String, count: Int)] {
        var map: [String: Int] = [:]
        for entry in entries {
            let name = entry.category.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            map[name, default: 0] += 1
        }
        return map.keys.sorted().map { ($0, map[$0] ?? 0) }
    }

    var allCategoryNames: [String] {
        categories.map(\.name)
    }

    var tags: [(name: String, count: Int)] {
        var map: [String: Int] = [:]
        for entry in entries {
            for tag in entry.tags {
                map[tag, default: 0] += 1
            }
        }
        return map.keys.sorted().map { ($0, map[$0] ?? 0) }
    }

    var agentEnabledCount: Int {
        entries.filter(\.agentEnabled).count
    }

    var filteredEntries: [SecretEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries
            .filter { entry in
                switch selection {
                case .all:
                    break
                case .agentEnabled:
                    if !entry.agentEnabled { return false }
                case .category(let cat):
                    if entry.category.caseInsensitiveCompare(cat) != .orderedSame { return false }
                case .tag(let tag):
                    if !entry.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                        return false
                    }
                }
                guard !query.isEmpty else { return true }
                return entry.key.lowercased().contains(query)
                    || entry.category.lowercased().contains(query)
                    || entry.note.lowercased().contains(query)
                    || entry.tags.contains(where: { $0.lowercased().contains(query) })
            }
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
    }

    var selectedEntry: SecretEntry? {
        guard let id = selectedEntryID else { return nil }
        return entries.first(where: { $0.id == id })
    }

    // MARK: - Vault Lifecycle

    func createVault(password: String, confirmPassword: String, enableTouchID: Bool) {
        errorMessage = nil
        guard !isBusy else { return }
        guard !password.isEmpty else {
            errorMessage = "主密码不能为空。"
            return
        }
        guard password == confirmPassword else {
            errorMessage = "两次输入的主密码不一致。"
            return
        }
        isBusy = true
        let storeRef = self.store
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try storeRef.createVault(password: password, touchIDEnabled: enableTouchID) }
            }.value
            self.isBusy = false
            switch outcome {
            case .success(let result):
                if enableTouchID {
                    try? KeychainHelper.storeMasterKey(
                        CryptoEngine.symmetricKeyData(result.key),
                        account: store.keychainAccount
                    )
                }
                vaultExists = true
                applyUnlocked(result.payload, key: result.key, salt: result.salt, iterations: result.iterations)
                store.appendAudit(AuditEvent(action: "unlock", keys: [], target: "create vault", allowed: true))
                refreshAudit()
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
    }

    func unlockWithPassword(_ password: String) {
        errorMessage = nil
        guard !isBusy else { return }
        guard !password.isEmpty else {
            errorMessage = "请输入主密码。"
            return
        }
        isBusy = true
        let storeRef = self.store
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try storeRef.unlock(password: password) }
            }.value
            self.isBusy = false
            switch outcome {
            case .success(let result):
                // Always refresh the local Keychain ACL when Touch ID is enabled so
                // app upgrades/re-signing never cause repeated Keychain password prompts.
                if result.payload.touchIDEnabled {
                    try? KeychainHelper.storeMasterKey(
                        CryptoEngine.symmetricKeyData(result.key),
                        account: store.keychainAccount
                    )
                }
                applyUnlocked(result.payload, key: result.key, salt: result.salt, iterations: result.iterations)
                store.appendAudit(AuditEvent(action: "unlock", keys: [], target: "password", allowed: true))
                refreshAudit()
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
    }

    func unlockWithTouchID() {
        errorMessage = nil
        guard !isBusy else { return }
        isBusy = true
        let storeRef = self.store
        let account = store.keychainAccount
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { () -> (VaultPayload, SymmetricKey, Data, Int) in
                    let rawKey = try KeychainHelper.loadMasterKey(
                        account: account,
                        reason: "解锁 KeyBox 本地离线密钥库"
                    )
                    return try storeRef.unlock(rawKey: rawKey)
                }
            }.value
            self.isBusy = false
            switch outcome {
            case .success(let result):
                applyUnlocked(result.0, key: result.1, salt: result.2, iterations: result.3)
                store.appendAudit(AuditEvent(action: "unlock", keys: [], target: "touch-id", allowed: true))
                refreshAudit()
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
    }

    private func applyUnlocked(_ payload: VaultPayload, key: SymmetricKey, salt: Data, iterations: Int) {
        self.entries = payload.entries
        self.touchIDEnabled = payload.touchIDEnabled
        self.autoLockMinutes = payload.autoLockMinutes
        self.lockOnSleepOrScreenLock = payload.lockOnSleepOrScreenLock
        self.masterKey = key
        self.salt = salt
        self.iterations = iterations
        self.draftNewEntry = nil
        self.isUnlocked = true
        self.selectedEntryID = filteredEntries.first?.id
        startBroker()
        resetAutoLockTimer()
    }

    func lock() {
        stopBroker()
        autoLockTask?.cancel()
        autoLockTask = nil

        // Drain FIFO approval queue so no broker callers hang forever.
        for req in approvalQueue {
            req.continuation.resume(returning: false)
        }
        approvalQueue.removeAll()
        pendingApproval = nil

        masterKey = nil
        salt = nil
        entries = []
        selectedEntryID = nil
        draftNewEntry = nil
        isUnlocked = false
        showSettingsSheet = false
        showDotEnvSheet = false
        showImportEnvSheet = false
        showBatchManageSheet = false
    }

    func shutdown() {
        stopBroker()
        autoLockTask?.cancel()
    }

    func resetAutoLockTimer() {
        autoLockTask?.cancel()
        guard isUnlocked, autoLockMinutes > 0 else { return }
        let minutes = autoLockMinutes
        autoLockTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.lock()
        }
    }

    // MARK: - Persistence & CRUD

    private func persist() throws {
        guard let masterKey, let salt else {
            throw KeyBoxError.invalidPassword
        }
        let payload = VaultPayload(
            version: KeyBoxInfo.vaultFormatVersion,
            entries: entries,
            touchIDEnabled: touchIDEnabled,
            autoLockMinutes: autoLockMinutes,
            lockOnSleepOrScreenLock: lockOnSleepOrScreenLock
        )
        try store.save(payload: payload, key: masterKey, salt: salt, iterations: iterations)
    }

    func beginCreatingNewEntry() {
        errorMessage = nil
        let defaultCat: String
        if case .category(let cat) = selection {
            defaultCat = cat
        } else {
            defaultCat = ""
        }
        let defaultTags: [String]
        if case .tag(let tag) = selection {
            defaultTags = [tag]
        } else {
            defaultTags = []
        }
        draftNewEntry = SecretEntry(
            key: "",
            value: "",
            category: defaultCat,
            tags: defaultTags,
            agentEnabled: false,
            allowPlainRead: false,
            allowedDomains: [],
            requireApproval: false
        )
        selectedEntryID = nil
    }

    func cancelCreatingNewEntry() {
        draftNewEntry = nil
        errorMessage = nil
        if selectedEntryID == nil {
            selectedEntryID = filteredEntries.first?.id
        }
    }

    func saveEntry(_ updated: SecretEntry) -> Bool {
        errorMessage = nil
        resetAutoLockTimer()
        let cleanedKey = updated.key.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedEnvName = updated.envName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try KeyValidator.validateKeyName(cleanedKey)
            try KeyValidator.validateEnvName(cleanedEnvName, allowEmpty: true)
        } catch {
            errorMessage = error.localizedDescription
            return false
        }

        if entries.contains(where: { $0.id != updated.id && $0.key == cleanedKey }) {
            errorMessage = KeyBoxError.duplicateKeyName(cleanedKey).localizedDescription
            return false
        }

        var normalized = updated
        normalized.key = cleanedKey
        normalized.envName = cleanedEnvName
        normalized.category = updated.category.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.tags = KeyValidator.normalizeTags(updated.tags)
        normalized.allowedDomains = KeyValidator.normalizeDomains(updated.allowedDomains)
        normalized.updatedAt = Date()

        guard let idx = entries.firstIndex(where: { $0.id == updated.id }) else {
            entries.append(normalized)
            draftNewEntry = nil
            selectedEntryID = normalized.id
            do {
                try persist()
                showStatus("已新增「\(normalized.key)」")
                return true
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
        }

        entries[idx] = normalized
        do {
            try persist()
            showStatus("已保存「\(normalized.key)」")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func deleteEntry(_ entry: SecretEntry) {
        errorMessage = nil
        resetAutoLockTimer()
        entries.removeAll { $0.id == entry.id }
        if selectedEntryID == entry.id {
            selectedEntryID = filteredEntries.first?.id
        }
        do {
            try persist()
            showStatus("已删除「\(entry.key)」")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Settings

    func setTouchIDEnabled(_ enabled: Bool) {
        errorMessage = nil
        guard let masterKey else { return }
        if enabled {
            do {
                try KeychainHelper.storeMasterKey(
                    CryptoEngine.symmetricKeyData(masterKey),
                    account: store.keychainAccount
                )
                touchIDEnabled = true
                try persist()
                showStatus("已启用 Touch ID 辅助解锁（仅限本机，不同步 iCloud）。")
            } catch {
                errorMessage = error.localizedDescription
            }
        } else {
            KeychainHelper.deleteMasterKey(account: store.keychainAccount)
            touchIDEnabled = false
            do {
                try persist()
                showStatus("已关闭 Touch ID 辅助解锁并清除钥匙串缓存。")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func changeMasterPassword(currentPassword: String, newPassword: String, confirmPassword: String) -> Bool {
        errorMessage = nil
        guard !newPassword.isEmpty else {
            errorMessage = "新密码不能为空。"
            return false
        }
        guard newPassword == confirmPassword else {
            errorMessage = "两次输入的新密码不一致。"
            return false
        }
        do {
            _ = try store.unlock(password: currentPassword)
            let newSalt = try CryptoEngine.generateSalt()
            let newKey = try CryptoEngine.deriveKey(password: newPassword, salt: newSalt, iterations: CryptoEngine.defaultIterations)
            self.salt = newSalt
            self.masterKey = newKey
            self.iterations = CryptoEngine.defaultIterations
            try persist()
            if touchIDEnabled {
                try KeychainHelper.storeMasterKey(
                    CryptoEngine.symmetricKeyData(newKey),
                    account: store.keychainAccount
                )
            }
            showStatus("主密码已更新。")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func setAutoLockMinutes(_ minutes: Int) {
        autoLockMinutes = minutes
        do {
            try persist()
            resetAutoLockTimer()
            showStatus(minutes > 0 ? "已设置无操作 \(minutes) 分钟后自动锁定。" : "已关闭无操作自动锁定。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setLockOnSleepOrScreenLock(_ enabled: Bool) {
        lockOnSleepOrScreenLock = enabled
        do {
            try persist()
            showStatus(enabled ? "已开启休眠或锁屏时自动锁定。" : "已关闭休眠或锁屏时自动锁定。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func restoreEncryptedBackup() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "选择要恢复的加密备份（vault.enc）"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let sourceURL = panel.url else { return false }

        do {
            let data = try Data(contentsOf: sourceURL)
            // Validate encrypted envelope before touching the live vault.
            _ = try CryptoEngine.decodeEnvelope(data)

            let fm = FileManager.default
            if fm.fileExists(atPath: store.vaultURL.path) {
                let ts = Int(Date().timeIntervalSince1970)
                let backupURL = store.baseDirectory.appendingPathComponent("vault.enc.bak.\(ts)")
                try? fm.copyItem(at: store.vaultURL, to: backupURL)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
            }
            try data.write(to: store.vaultURL, options: [.atomic])
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.vaultURL.path)
            KeychainHelper.deleteMasterKey(account: store.keychainAccount)
            vaultExists = true
            lock()
            showStatus("已恢复加密备份，请使用该备份对应的主密码重新解锁。")
            return true
        } catch {
            errorMessage = "恢复备份失败：\(error.localizedDescription)"
            return false
        }
    }

    func importEntriesFromGUI(
        items: [BrokerImportEnvItem],
        category: String,
        tags: [String],
        agentEnabled: Bool,
        allowPlainRead: Bool,
        requireApproval: Bool
    ) -> Bool {
        errorMessage = nil
        resetAutoLockTimer()
        let cleanedCat = category.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedTags = KeyValidator.normalizeTags(tags)
        var createdCount = 0
        var updatedCount = 0

        for item in items {
            let cleanedKey = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedEnv = item.envName.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                try KeyValidator.validateKeyName(cleanedKey)
                try KeyValidator.validateEnvName(cleanedEnv, allowEmpty: true)
            } catch {
                errorMessage = error.localizedDescription
                return false
            }

            if let idx = entries.firstIndex(where: { $0.key == cleanedKey }) {
                var existing = entries[idx]
                existing.value = item.value
                existing.envName = cleanedEnv
                if !cleanedCat.isEmpty { existing.category = cleanedCat }
                if !cleanedTags.isEmpty { existing.tags = KeyValidator.normalizeTags(existing.tags + cleanedTags) }
                existing.agentEnabled = agentEnabled
                existing.allowPlainRead = allowPlainRead
                existing.requireApproval = requireApproval
                existing.updatedAt = Date()
                entries[idx] = existing
                updatedCount += 1
            } else {
                entries.append(SecretEntry(
                    key: cleanedKey,
                    value: item.value,
                    envName: cleanedEnv,
                    category: cleanedCat,
                    tags: cleanedTags,
                    agentEnabled: agentEnabled,
                    allowPlainRead: allowPlainRead,
                    requireApproval: requireApproval
                ))
                createdCount += 1
            }
        }

        do {
            try persist()
            store.appendAudit(AuditEvent(
                action: "import-env",
                keys: items.map(\.key).sorted(),
                target: "gui-import",
                allowed: true,
                reason: "created:\(createdCount), updated:\(updatedCount)"
            ))
            refreshAudit()
            showStatus("批量导入完成：新增 \(createdCount) 条，更新 \(updatedCount) 条。")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func applyBatchUpdate(
        ids: Set<UUID>,
        category: String?,
        addTags: [String],
        removeTags: [String],
        agentEnabled: Bool?,
        allowPlainRead: Bool?,
        requireApproval: Bool?
    ) -> Bool {
        errorMessage = nil
        resetAutoLockTimer()
        guard !ids.isEmpty else { return false }

        let removeSet = Set(removeTags.map { $0.lowercased() })
        var changedKeys: [String] = []
        for idx in entries.indices where ids.contains(entries[idx].id) {
            var entry = entries[idx]
            if let category {
                entry.category = category.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !addTags.isEmpty || !removeSet.isEmpty {
                var tags = entry.tags.filter { !removeSet.contains($0.lowercased()) }
                tags.append(contentsOf: addTags)
                entry.tags = KeyValidator.normalizeTags(tags)
            }
            if let agentEnabled { entry.agentEnabled = agentEnabled }
            if let allowPlainRead { entry.allowPlainRead = allowPlainRead }
            if let requireApproval { entry.requireApproval = requireApproval }
            entry.updatedAt = Date()
            entries[idx] = entry
            changedKeys.append(entry.key)
        }

        do {
            try persist()
            store.appendAudit(AuditEvent(action: "set", keys: changedKeys.sorted(), target: "batch-update", allowed: true, reason: "count:\(changedKeys.count)"))
            refreshAudit()
            showStatus("已批量更新 \(changedKeys.count) 条密钥。")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func batchDelete(ids: Set<UUID>) {
        errorMessage = nil
        resetAutoLockTimer()
        let deletedKeys = entries.filter { ids.contains($0.id) }.map(\.key).sorted()
        guard !deletedKeys.isEmpty else { return }
        entries.removeAll { ids.contains($0.id) }
        if let sel = selectedEntryID, ids.contains(sel) {
            selectedEntryID = filteredEntries.first?.id
        }
        do {
            try persist()
            store.appendAudit(AuditEvent(action: "set", keys: deletedKeys, target: "batch-delete", allowed: true, reason: "count:\(deletedKeys.count)"))
            refreshAudit()
            showStatus("已批量删除 \(deletedKeys.count) 条密钥。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func exportEncryptedBackup() {
        let panel = NSSavePanel()
        panel.title = "导出加密备份（vault.enc）"
        panel.nameFieldStringValue = "keybox-vault-backup.enc"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportEncryptedBackup(to: url)
            showStatus("已导出加密备份：\(url.lastPathComponent)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func generateDotEnvFromGUI(mappings: [DotEnvMapping], to url: URL, merge: Bool) -> Bool {
        errorMessage = nil
        resetAutoLockTimer()
        guard !mappings.isEmpty else {
            errorMessage = "请至少选择一条密钥。"
            return false
        }

        var secrets: [String: String] = [:]
        var usedKeys: [String] = []
        for mapping in mappings {
            guard let entry = entries.first(where: { $0.key == mapping.keyName }) else {
                errorMessage = KeyBoxError.keyNotFound(mapping.keyName).localizedDescription
                return false
            }
            secrets[entry.key] = entry.value
            usedKeys.append(entry.key)
        }

        let uniqueKeys = Array(Set(usedKeys)).sorted()
        let existingContent = (merge && FileManager.default.fileExists(atPath: url.path))
            ? try? String(contentsOf: url, encoding: .utf8)
            : nil

        do {
            let content = try DotEnvEngine.renderEntries(
                mappings: mappings,
                secrets: secrets,
                existingContent: existingContent,
                merge: merge
            )
            try DotEnvEngine.writeDotEnvFile(content: content, to: url)
            store.appendAudit(AuditEvent(action: "dotenv", keys: uniqueKeys, target: url.path, allowed: true, reason: merge ? "gui-merge" : "gui-write"))
            refreshAudit()
            showStatus("已生成 \(url.lastPathComponent)（共 \(mappings.count) 个变量，权限 0600）")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func copySecretWithAutoClear(_ value: String, seconds: Int = 30) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
        let copiedChangeCount = pb.changeCount

        clipboardClearWorkItem?.cancel()
        let work = DispatchWorkItem {
            if pb.changeCount == copiedChangeCount {
                pb.clearContents()
            }
        }
        clipboardClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: work)
        showStatus("已复制，将在 \(seconds) 秒后自动清空剪贴板。")
    }

    func refreshAudit() {
        auditEvents = store.readAudit(limit: 200)
    }

    func showStatus(_ message: String) {
        statusMessage = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if self?.statusMessage == message {
                self?.statusMessage = nil
            }
        }
    }

    // MARK: - Local Broker Server

    private func startBroker() {
        stopBroker()
        let server = BrokerServer(socketURL: store.brokerSocketURL) { [weak self] request in
            guard let self else { return .failure("KeyBox 已锁定") }
            return await self.handleBrokerRequest(request)
        }
        do {
            try server.start()
            brokerServer = server
        } catch {
            errorMessage = "启动本地代理失败：\(error.localizedDescription)"
        }
    }

    private func stopBroker() {
        brokerServer?.stop()
        brokerServer = nil
    }

    private func requestApproval(action: String, keys: [String], target: String) async -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        return await withCheckedContinuation { continuation in
            let req = ApprovalRequest(action: action, keys: keys, target: target, continuation: continuation)
            self.approvalQueue.append(req)
            if self.pendingApproval == nil {
                self.pendingApproval = self.approvalQueue.first
            }
        }
    }

    func resolveApproval(allow: Bool) {
        guard !approvalQueue.isEmpty else {
            pendingApproval = nil
            return
        }
        let req = approvalQueue.removeFirst()
        pendingApproval = approvalQueue.first
        req.continuation.resume(returning: allow)
    }

    private func handleBrokerRequest(_ request: BrokerRequest) async -> BrokerResponse {
        guard isUnlocked else {
            return .failure("KeyBox 已锁定")
        }
        resetAutoLockTimer()

        if request.action == "import-env" {
            guard let req = request.importEnvRequest, !req.items.isEmpty else {
                return .failure("无效的 import-env 请求")
            }
            var created = 0
            var updated = 0
            var skipped: [String] = []
            var touchedKeys: [String] = []
            let cleanedCat = req.category.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedTags = KeyValidator.normalizeTags(req.tags)

            for item in req.items {
                let cleanedKey = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanedEnv = item.envName.trimmingCharacters(in: .whitespacesAndNewlines)
                do {
                    try KeyValidator.validateKeyName(cleanedKey)
                    try KeyValidator.validateEnvName(cleanedEnv, allowEmpty: true)
                } catch {
                    return .failure(error.localizedDescription)
                }

                if let idx = entries.firstIndex(where: { $0.key == cleanedKey }) {
                    var existing = entries[idx]
                    guard existing.agentEnabled else {
                        skipped.append(cleanedKey)
                        continue
                    }
                    existing.value = item.value
                    if !cleanedEnv.isEmpty { existing.envName = cleanedEnv }
                    if !cleanedCat.isEmpty { existing.category = cleanedCat }
                    if !cleanedTags.isEmpty { existing.tags = cleanedTags }
                    if !req.note.isEmpty { existing.note = req.note }
                    existing.agentEnabled = req.agentEnabled
                    existing.allowPlainRead = req.allowPlainRead
                    existing.requireApproval = req.requireApproval
                    existing.updatedAt = Date()
                    entries[idx] = existing
                    updated += 1
                    touchedKeys.append(cleanedKey)
                } else {
                    entries.append(SecretEntry(
                        key: cleanedKey,
                        value: item.value,
                        envName: cleanedEnv,
                        category: cleanedCat,
                        tags: cleanedTags,
                        note: req.note,
                        agentEnabled: req.agentEnabled,
                        allowPlainRead: req.allowPlainRead,
                        requireApproval: req.requireApproval
                    ))
                    created += 1
                    touchedKeys.append(cleanedKey)
                }
            }

            do {
                try persist()
                store.appendAudit(AuditEvent(
                    action: "import-env",
                    keys: touchedKeys.sorted(),
                    target: "batch-import",
                    allowed: true,
                    reason: "created:\(created), updated:\(updated), skipped:\(skipped.count)"
                ))
                refreshAudit()
                var msg = "批量导入完成：新增 \(created) 条，更新 \(updated) 条"
                if !skipped.isEmpty {
                    msg += "，跳过受保护条目 \(skipped.count) 条（\(skipped.joined(separator: ", "))）"
                }
                showStatus(msg)
                return BrokerResponse(ok: true, stdout: msg + "\n")
            } catch {
                return .failure(error.localizedDescription)
            }
        }

        if request.action == "set" {
            guard let req = request.setRequest else {
                return .failure("无效的 set 请求")
            }
            let cleanedKey = req.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedEnvName = req.envName?.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                try KeyValidator.validateKeyName(cleanedKey)
                if let cleanedEnvName {
                    try KeyValidator.validateEnvName(cleanedEnvName, allowEmpty: true)
                }
            } catch {
                return .failure(error.localizedDescription)
            }

            if let existingIdx = entries.firstIndex(where: { $0.key == cleanedKey }) {
                var existing = entries[existingIdx]
                guard existing.agentEnabled else {
                    let msg = KeyBoxError.overwriteProtectedKey(cleanedKey).localizedDescription
                    store.appendAudit(AuditEvent(action: "set", keys: [cleanedKey], target: "overwrite denied", allowed: false, reason: msg))
                    refreshAudit()
                    return .failure(msg)
                }
                if existing.requireApproval {
                    let approved = await requestApproval(action: "set", keys: [cleanedKey], target: "更新密钥 \(cleanedKey)")
                    if !approved {
                        store.appendAudit(AuditEvent(action: "set", keys: [cleanedKey], target: "更新密钥 \(cleanedKey)", allowed: false, reason: "user denied"))
                        refreshAudit()
                        return .failure(KeyBoxError.approvalDenied("更新密钥 \(cleanedKey)").localizedDescription)
                    }
                }
                if let value = req.value { existing.value = value }
                if let cleanedEnvName { existing.envName = cleanedEnvName }
                if let category = req.category { existing.category = category.trimmingCharacters(in: .whitespacesAndNewlines) }
                if let tags = req.tags { existing.tags = KeyValidator.normalizeTags(tags) }
                if let note = req.note { existing.note = note }
                if let agentEnabled = req.agentEnabled { existing.agentEnabled = agentEnabled }
                if let allowPlainRead = req.allowPlainRead { existing.allowPlainRead = allowPlainRead }
                if let allowedDomains = req.allowedDomains { existing.allowedDomains = KeyValidator.normalizeDomains(allowedDomains) }
                if let requireApproval = req.requireApproval { existing.requireApproval = requireApproval }
                existing.updatedAt = Date()
                entries[existingIdx] = existing
                do {
                    try persist()
                    store.appendAudit(AuditEvent(action: "set", keys: [cleanedKey], target: "update", allowed: true))
                    refreshAudit()
                    return BrokerResponse(ok: true, stdout: "已写入密钥：\(cleanedKey)\n")
                } catch {
                    return .failure(error.localizedDescription)
                }
            } else {
                guard let value = req.value else {
                    return .failure(KeyBoxError.invalidArgument("新增密钥「\(cleanedKey)」必须提供 value（--value 或 --value-stdin）").localizedDescription)
                }
                let entry = SecretEntry(
                    key: cleanedKey,
                    value: value,
                    envName: cleanedEnvName ?? "",
                    category: (req.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    tags: KeyValidator.normalizeTags(req.tags ?? []),
                    note: req.note ?? "",
                    agentEnabled: req.agentEnabled ?? false,
                    allowPlainRead: req.allowPlainRead ?? false,
                    allowedDomains: KeyValidator.normalizeDomains(req.allowedDomains ?? []),
                    requireApproval: req.requireApproval ?? false
                )
                entries.append(entry)
                do {
                    try persist()
                    store.appendAudit(AuditEvent(action: "set", keys: [cleanedKey], target: "create", allowed: true))
                    refreshAudit()
                    return BrokerResponse(ok: true, stdout: "已写入密钥：\(cleanedKey)\n")
                } catch {
                    return .failure(error.localizedDescription)
                }
            }
        }

        if request.action == "get" {
            guard request.keys.count == 1, let keyName = request.keys.first else {
                return .failure("无效的 get 请求：需要指定单个密钥名称")
            }
            guard let entry = entries.first(where: { $0.key == keyName }) else {
                store.appendAudit(AuditEvent(action: "get", keys: [keyName], target: "plain read", allowed: false, reason: "key not found"))
                refreshAudit()
                return .failure(KeyBoxError.keyNotFound(keyName).localizedDescription)
            }
            do {
                try SecurityPolicy.validatePlainRead(entry: entry)
            } catch {
                store.appendAudit(AuditEvent(action: "get", keys: [keyName], target: "plain read", allowed: false, reason: error.localizedDescription))
                refreshAudit()
                return .failure(error.localizedDescription)
            }
            if entry.requireApproval {
                let approved = await requestApproval(action: "get", keys: [keyName], target: "明文读取密钥 \(keyName)")
                if !approved {
                    store.appendAudit(AuditEvent(action: "get", keys: [keyName], target: "plain read", allowed: false, reason: "user denied"))
                    refreshAudit()
                    return .failure(KeyBoxError.approvalDenied("明文读取密钥 \(keyName)").localizedDescription)
                }
            }
            store.appendAudit(AuditEvent(action: "get", keys: [keyName], target: "plain read", allowed: true))
            refreshAudit()
            return BrokerResponse(ok: true, value: entry.value)
        }

        if request.action == "dotenv" {
            guard let req = request.dotEnvRequest else {
                return .failure("无效的 dotenv 请求")
            }
            let outputURL = URL(fileURLWithPath: (req.outputPath as NSString).expandingTildeInPath).standardizedFileURL
            let requiredKeys: [String]
            if let tpl = req.templateContent {
                requiredKeys = Array(Set(DotEnvEngine.extractTemplateKeys(from: tpl) + req.mappings.map(\.keyName))).sorted()
            } else {
                requiredKeys = Array(Set(req.mappings.map(\.keyName))).sorted()
            }
            guard !requiredKeys.isEmpty else {
                return .failure("未指定任何要写入 .env 的密钥")
            }

            var secrets: [String: String] = [:]
            var needsApproval = false
            for keyName in requiredKeys {
                guard let entry = entries.first(where: { $0.key == keyName }) else {
                    store.appendAudit(AuditEvent(action: "dotenv", keys: requiredKeys, target: outputURL.path, allowed: false, reason: "key not found"))
                    refreshAudit()
                    return .failure(KeyBoxError.keyNotFound(keyName).localizedDescription)
                }
                do {
                    try SecurityPolicy.validateAgentAccess(entry: entry)
                } catch {
                    store.appendAudit(AuditEvent(action: "dotenv", keys: requiredKeys, target: outputURL.path, allowed: false, reason: error.localizedDescription))
                    refreshAudit()
                    return .failure(error.localizedDescription)
                }
                secrets[keyName] = entry.value
                if entry.requireApproval {
                    needsApproval = true
                }
            }

            if needsApproval {
                let approved = await requestApproval(action: "dotenv", keys: requiredKeys, target: "生成 .env 文件：\(outputURL.path)")
                if !approved {
                    store.appendAudit(AuditEvent(action: "dotenv", keys: requiredKeys, target: outputURL.path, allowed: false, reason: "user denied"))
                    refreshAudit()
                    return .failure(KeyBoxError.approvalDenied(outputURL.path).localizedDescription)
                }
            }

            do {
                let rendered: String
                let writtenVarNames: [String]
                if let tpl = req.templateContent {
                    rendered = try DotEnvEngine.renderTemplate(tpl, secrets: secrets)
                    writtenVarNames = DotEnvEngine.parseEnvFile(rendered).map(\.name)
                } else {
                    let existingContent = (req.merge && FileManager.default.fileExists(atPath: outputURL.path))
                        ? try? String(contentsOf: outputURL, encoding: .utf8)
                        : nil
                    rendered = try DotEnvEngine.renderEntries(
                        mappings: req.mappings,
                        secrets: secrets,
                        existingContent: existingContent,
                        merge: req.merge
                    )
                    writtenVarNames = req.mappings.map(\.envName)
                }
                try DotEnvEngine.writeDotEnvFile(content: rendered, to: outputURL)
                store.appendAudit(AuditEvent(action: "dotenv", keys: requiredKeys, target: outputURL.path, allowed: true, reason: req.merge ? "merge" : "write"))
                refreshAudit()
                let summary = "已生成 \(outputURL.path)（权限 0600，变量：\(writtenVarNames.joined(separator: ", "))）\n"
                return BrokerResponse(ok: true, stdout: summary)
            } catch {
                store.appendAudit(AuditEvent(action: "dotenv", keys: requiredKeys, target: outputURL.path, allowed: false, reason: error.localizedDescription))
                refreshAudit()
                return .failure(error.localizedDescription)
            }
        }

        let uniqueKeys = Array(Set(request.keys)).sorted()
        var matchedEntries: [SecretEntry] = []
        var secrets: [String: String] = [:]
        var needsApproval = false

        let targetDesc: String
        if request.action == "fetch", let fetch = request.fetchRequest {
            let host = URL(string: fetch.url)?.host ?? fetch.url
            targetDesc = "\(fetch.method) \(host)"
        } else {
            targetDesc = (request.command ?? []).joined(separator: " ")
        }

        for keyName in uniqueKeys {
            guard let entry = entries.first(where: { $0.key == keyName }) else {
                store.appendAudit(AuditEvent(action: request.action, keys: uniqueKeys, target: targetDesc, allowed: false, reason: "key not found"))
                refreshAudit()
                return .failure(KeyBoxError.keyNotFound(keyName).localizedDescription)
            }
            do {
                try SecurityPolicy.validateAgentAccess(entry: entry)
            } catch {
                store.appendAudit(AuditEvent(action: request.action, keys: uniqueKeys, target: targetDesc, allowed: false, reason: error.localizedDescription))
                refreshAudit()
                return .failure(error.localizedDescription)
            }
            matchedEntries.append(entry)
            secrets[keyName] = entry.value
            if entry.requireApproval {
                needsApproval = true
            }
        }

        if request.action == "fetch" {
            guard let fetch = request.fetchRequest, let url = URL(string: fetch.url) else {
                return .failure("无效的 fetch 请求")
            }
            do {
                try SecurityPolicy.validateFetchURL(url, for: matchedEntries, allowHTTPLocalhost: fetch.allowHTTPLocalhost)
            } catch {
                store.appendAudit(AuditEvent(action: "fetch", keys: uniqueKeys, target: targetDesc, allowed: false, reason: error.localizedDescription))
                refreshAudit()
                return .failure(error.localizedDescription)
            }

            if needsApproval {
                let approved = await requestApproval(action: "fetch", keys: uniqueKeys, target: targetDesc)
                if !approved {
                    store.appendAudit(AuditEvent(action: "fetch", keys: uniqueKeys, target: targetDesc, allowed: false, reason: "user denied"))
                    refreshAudit()
                    return .failure(KeyBoxError.approvalDenied(targetDesc).localizedDescription)
                }
            }

            let storeRef = self.store
            let response = await Task.detached(priority: .userInitiated) {
                do {
                    let res = try BlindExecutor.performFetch(
                        url: url,
                        method: fetch.method,
                        headers: fetch.headers,
                        body: fetch.body,
                        secrets: secrets,
                        allowedEntries: matchedEntries,
                        allowHTTPLocalhost: fetch.allowHTTPLocalhost
                    )
                    storeRef.appendAudit(AuditEvent(action: "fetch", keys: uniqueKeys, target: targetDesc, allowed: true, reason: "HTTP \(res.statusCode)"))
                    return BrokerResponse(ok: true, statusCode: res.statusCode, headers: res.headers, stdout: res.body)
                } catch {
                    storeRef.appendAudit(AuditEvent(action: "fetch", keys: uniqueKeys, target: targetDesc, allowed: false, reason: error.localizedDescription))
                    return BrokerResponse.failure(error.localizedDescription)
                }
            }.value
            refreshAudit()
            return response
        }

        if request.action == "run" {
            let mappings = request.envMappings ?? matchedEntries.map { EnvMapping(envName: $0.resolvedEnvName, keyName: $0.key) }
            let command = request.command ?? []
            guard !command.isEmpty else {
                return .failure("缺少要执行的命令")
            }

            var literalEnv: [String: String] = [:]
            if let envFileContent = request.envFileContent {
                do {
                    let rendered = try DotEnvEngine.renderTemplate(envFileContent, secrets: secrets)
                    for item in DotEnvEngine.parseEnvFile(rendered) {
                        literalEnv[item.name] = item.value
                    }
                } catch {
                    store.appendAudit(AuditEvent(action: "run", keys: uniqueKeys, target: targetDesc, allowed: false, reason: error.localizedDescription))
                    refreshAudit()
                    return .failure(error.localizedDescription)
                }
            }

            if needsApproval {
                let approved = await requestApproval(action: "run", keys: uniqueKeys, target: targetDesc)
                if !approved {
                    store.appendAudit(AuditEvent(action: "run", keys: uniqueKeys, target: targetDesc, allowed: false, reason: "user denied"))
                    refreshAudit()
                    return .failure(KeyBoxError.approvalDenied(targetDesc).localizedDescription)
                }
            }

            let storeRef = self.store
            let redactedTarget = SecretRedactor.redact(targetDesc, secrets: secrets)
            let finalMappings = request.envFileContent != nil ? [] : mappings
            let finalLiteralEnv = literalEnv
            let response = await Task.detached(priority: .userInitiated) {
                do {
                    let res = try BlindExecutor.runCommand(command: command, envMappings: finalMappings, secrets: secrets, literalEnv: finalLiteralEnv)
                    storeRef.appendAudit(AuditEvent(action: "run", keys: uniqueKeys, target: redactedTarget, allowed: true, reason: "exit:\(res.exitCode)"))
                    return BrokerResponse(ok: true, exitCode: res.exitCode, stdout: res.stdout, stderr: res.stderr)
                } catch {
                    storeRef.appendAudit(AuditEvent(action: "run", keys: uniqueKeys, target: redactedTarget, allowed: false, reason: error.localizedDescription))
                    return BrokerResponse.failure(error.localizedDescription)
                }
            }.value
            refreshAudit()
            return response
        }

        return .failure("不支持的代理动作：\(request.action)")
    }
}
