import CryptoKit
import Darwin
import Foundation
import KeyBoxCore

enum CLIRunner {
    static func run(arguments: [String]) -> Int32 {
        guard let command = arguments.first else {
            printHelp()
            return 0
        }
        let rest = Array(arguments.dropFirst())
        let store = VaultStore()

        do {
            switch command {
            case "--version", "-v":
                print("keybox \(KeyBoxInfo.version)")
                return 0
            case "help", "--help", "-h":
                printHelp()
                return 0
            case "init":
                try handleInit(args: rest, store: store)
                return 0
            case "list":
                try handleList(args: rest, store: store)
                return 0
            case "info":
                try handleInfo(args: rest, store: store)
                return 0
            case "categories":
                try handleCategories(args: rest, store: store)
                return 0
            case "tags":
                try handleTags(args: rest, store: store)
                return 0
            case "set":
                try handleSet(args: rest, store: store)
                return 0
            case "get":
                try handleGet(args: rest, store: store)
                return 0
            case "dotenv", "envfile":
                try handleDotEnv(args: rest, store: store)
                return 0
            case "import-env":
                try handleImportEnv(args: rest, store: store)
                return 0
            case "install-skill":
                try handleInstallSkill(args: rest)
                return 0
            case "audit":
                try handleAudit(args: rest, store: store)
                return 0
            case "run":
                return try handleRun(args: rest, store: store)
            case "fetch":
                return try handleFetch(args: rest, store: store)
            default:
                throw KeyBoxError.invalidArgument("未知命令：\(command)")
            }
        } catch {
            writeStderr("错误：\(error.localizedDescription)\n")
            return 1
        }
    }

    private static func printHelp() {
        let text = """
        KeyBox \(KeyBoxInfo.version) — 100% 本地离线 KV 密钥管理器（支持盲注与按条目授权读写）

        用法:
          keybox                                           打开 KeyBox 桌面应用
          keybox init [--password-stdin]                   初始化本地加密密钥库（vault.enc）
          keybox list [--category C] [--tag T] [--agent-only] [--json]
                                                           列出密钥元数据（不含明文值）
          keybox info <KEY> [--json]                       查看单条密钥元数据与安全策略
          keybox categories [--json]                       列出所有分类及计数
          keybox tags [--json]                             列出所有标签及计数
          keybox set <KEY> [--value VAL | --value-stdin] [--env-name ENV_VAR]
                     [--category C] [--tag T]... [--note TEXT]
                     [--agent-enabled | --no-agent] [--allow-plain | --no-plain]
                     [--domain D]... [--require-approval | --no-approval]
                                                           传入/写入或更新一条 KV 密钥（含默认环境变量名）
          keybox get <KEY>                                 取得密钥明文（仅限已开启 allowPlainRead 的条目）
          keybox run [--key KEY]... [--env ENV=KEY]... [--category C]... [--tag T]...
                     [--env-file .env.tpl] -- <cmd> [args...]
                                                           盲注环境变量并执行子命令（输出自动脱敏）
          keybox dotenv -o <PATH> [--map ENV=KEY]... [--key KEY]...
                        [--category C]... [--tag T]... [-i .env.tpl] [--merge]
                                                           生成 .env 文件（自动设为 0600，支持自定义映射）
          keybox import-env <FILE> [--category C] [--tag T]... [--prefix P] [--note TEXT]
                            [--agent-enabled | --no-agent] [--allow-plain | --no-plain]
                            [--require-approval] [--generate-template <TPL_PATH>]
                                                           原子批量导入整个 .env/.dev.vars（只验证一次）
          keybox fetch <URL> --key KEY... [--method GET] [--header "Name: Value"]...
                       [--data STR] [--data-file PATH] [--allow-http-localhost]
                                                           域名白名单盲代理 HTTP 请求（用 {{KEY}} 占位符）
          keybox install-skill [--status | --all | --antigravity | --claude | --codex | --agents | --cursor]
                               [--dir <PATH>] [--with-cli]
                                                           一键将内置中文 SKILL.md 写入对应 Agent 目录
          keybox audit [--tail N] [--json]                 查看本地审计日志
          keybox --version                                 显示版本号
          keybox help                                      显示本帮助信息

        环境变量:
          KEYBOX_HOME    指定密钥库目录（默认 ~/.keybox）

        安全说明:
          默认所有条目均禁止 Agent 访问与明文读取。高危 API Key 建议使用 fetch/run 盲注；
          仅对普通 KV 或测试键按需开启 --allow-plain 以允许 keybox get。
        """
        print(text)
    }

    private static func writeStderr(_ message: String) {
        if let data = message.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
    }

    private static func writeJSON<T: Encodable>(_ value: T) throws {
        let data = try KeyBoxJSON.makeEncoder(pretty: true).encode(value)
        if let str = String(data: data, encoding: .utf8) {
            print(str)
        }
    }

    private static func loadIndexOrThrow(store: VaultStore) throws -> IndexFile {
        if !store.indexExists() {
            if !store.vaultExists() {
                throw KeyBoxError.vaultNotFound(store.vaultURL.path)
            }
            throw KeyBoxError.indexNotFound(store.indexURL.path)
        }
        return try store.readIndex()
    }

    // MARK: - Metadata Commands

    private static func handleList(args: [String], store: VaultStore) throws {
        var categoryFilter: String?
        var tagFilter: String?
        var agentOnly = false
        var asJSON = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--category":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--category 需要参数") }
                categoryFilter = args[i]
            case "--tag":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--tag 需要参数") }
                tagFilter = args[i]
            case "--agent-only":
                agentOnly = true
            case "--json":
                asJSON = true
            default:
                throw KeyBoxError.invalidArgument("未知选项：\(arg)")
            }
            i += 1
        }

        let index = try loadIndexOrThrow(store: store)
        let filtered = index.entries.filter { entry in
            if agentOnly && !entry.agentEnabled { return false }
            if let cat = categoryFilter, entry.category.caseInsensitiveCompare(cat) != .orderedSame {
                return false
            }
            if let tag = tagFilter, !entry.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                return false
            }
            return true
        }

        if asJSON {
            try writeJSON(filtered)
            return
        }

        if filtered.isEmpty {
            print("没有匹配的密钥。")
            return
        }

        for entry in filtered {
            let cat = entry.category.isEmpty ? "未分类" : entry.category
            let tags = entry.tags.isEmpty ? "-" : entry.tags.joined(separator: ",")
            let agentFlag: String
            if !entry.agentEnabled {
                agentFlag = "Agent:关闭"
            } else if entry.requireApproval {
                agentFlag = "Agent:需审批"
            } else {
                agentFlag = "Agent:允许"
            }
            let plainFlag = entry.allowPlainRead ? "明文(get):允许" : "明文(get):禁止"
            let envFlag = entry.envName.isEmpty ? "" : "\tenv:\(entry.envName)"
            let domains = entry.allowedDomains.isEmpty ? "-" : entry.allowedDomains.joined(separator: ",")
            print("\(entry.key)\t[\(cat)]\ttags:\(tags)\(envFlag)\t\(agentFlag)\t\(plainFlag)\tdomains:\(domains)")
        }
    }

    private static func handleInfo(args: [String], store: VaultStore) throws {
        var keyName: String?
        var asJSON = false

        for arg in args {
            if arg == "--json" {
                asJSON = true
            } else if keyName == nil {
                keyName = arg
            } else {
                throw KeyBoxError.invalidArgument("多余参数：\(arg)")
            }
        }

        guard let keyName else {
            throw KeyBoxError.invalidArgument("用法：keybox info <KEY> [--json]")
        }

        let index = try loadIndexOrThrow(store: store)
        guard let entry = index.entries.first(where: { $0.key == keyName }) else {
            throw KeyBoxError.keyNotFound(keyName)
        }

        if asJSON {
            try writeJSON(entry)
            return
        }

        print("Key:              \(entry.key)")
        print("默认环境变量名:   \(entry.envName.isEmpty ? "\(entry.key)（默认同 Key 名）" : entry.envName)")
        print("分类:             \(entry.category.isEmpty ? "未分类" : entry.category)")
        print("标签:             \(entry.tags.isEmpty ? "无" : entry.tags.joined(separator: ", "))")
        print("Agent 盲注访问:   \(entry.agentEnabled ? "允许" : "禁止")")
        print("明文读取(get):    \(entry.allowPlainRead ? "允许" : "禁止")")
        print("每次需审批确认:   \(entry.requireApproval ? "是" : "否")")
        print("允许的目标域名:   \(entry.allowedDomains.isEmpty ? "（未配置）" : entry.allowedDomains.joined(separator: ", "))")
        if !entry.note.isEmpty {
            print("备注:             \(entry.note)")
        }
    }

    private static func handleCategories(args: [String], store: VaultStore) throws {
        let asJSON = args.contains("--json")
        let index = try loadIndexOrThrow(store: store)
        var counts: [String: Int] = [:]
        for entry in index.entries {
            let cat = entry.category.isEmpty ? "未分类" : entry.category
            counts[cat, default: 0] += 1
        }
        if asJSON {
            struct Item: Encodable {
                let name: String
                let count: Int
            }
            let items = counts.keys.sorted().map { Item(name: $0, count: counts[$0] ?? 0) }
            try writeJSON(items)
            return
        }

        if counts.isEmpty {
            print("暂无分类。")
            return
        }
        for key in counts.keys.sorted() {
            print("\(key)\t(\(counts[key] ?? 0))")
        }
    }

    private static func handleTags(args: [String], store: VaultStore) throws {
        let asJSON = args.contains("--json")
        let index = try loadIndexOrThrow(store: store)
        var counts: [String: Int] = [:]
        for entry in index.entries {
            for tag in entry.tags {
                counts[tag, default: 0] += 1
            }
        }

        if asJSON {
            struct Item: Encodable {
                let name: String
                let count: Int
            }
            let items = counts.keys.sorted().map { Item(name: $0, count: counts[$0] ?? 0) }
            try writeJSON(items)
            return
        }

        if counts.isEmpty {
            print("暂无标签。")
            return
        }
        for key in counts.keys.sorted() {
            print("\(key)\t(\(counts[key] ?? 0))")
        }
    }

    private static func handleAudit(args: [String], store: VaultStore) throws {
        var tail = 30
        var asJSON = false
        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--tail":
                i += 1
                guard i < args.count, let n = Int(args[i]), n > 0 else {
                    throw KeyBoxError.invalidArgument("--tail 需要正整数")
                }
                tail = n
            case "--json":
                asJSON = true
            default:
                throw KeyBoxError.invalidArgument("未知选项：\(arg)")
            }
            i += 1
        }

        let events = store.readAudit(limit: tail)
        if asJSON {
            try writeJSON(events)
            return
        }
        if events.isEmpty {
            print("暂无审计日志。")
            return
        }
        let formatter = ISO8601DateFormatter()
        for event in events {
            let status = event.allowed ? "ALLOW" : "DENY"
            let keys = event.keys.joined(separator: ",")
            let reason = event.reason.map { " | \($0)" } ?? ""
            print("\(formatter.string(from: event.timestamp))\t\(status)\t\(event.action)\t[\(keys)]\t\(event.target)\(reason)")
        }
    }

    // MARK: - Init / Set / Get Commands

    private static func handleInit(args: [String], store: VaultStore) throws {
        var passwordFromStdin = false
        for arg in args {
            switch arg {
            case "--password-stdin":
                passwordFromStdin = true
            default:
                throw KeyBoxError.invalidArgument("未知选项：\(arg)")
            }
        }

        let password: String
        if passwordFromStdin {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            var text = String(data: data, encoding: .utf8) ?? ""
            if let newline = text.firstIndex(where: { $0 == "\n" || $0 == "\r" }) {
                text = String(text[..<newline])
            }
            password = text
            guard !password.isEmpty else {
                throw KeyBoxError.invalidPassword
            }
        } else {
            guard isatty(STDIN_FILENO) != 0 else {
                throw KeyBoxError.invalidArgument("非交互终端请使用 --password-stdin 提供主密码。")
            }
            guard let firstPtr = getpass("设置 KeyBox 主密码: ") else {
                throw KeyBoxError.invalidPassword
            }
            let first = String(cString: firstPtr)
            guard let secondPtr = getpass("再次确认主密码: ") else {
                throw KeyBoxError.invalidPassword
            }
            let second = String(cString: secondPtr)
            guard !first.isEmpty else {
                throw KeyBoxError.invalidPassword
            }
            guard first == second else {
                throw KeyBoxError.invalidArgument("两次输入的主密码不一致。")
            }
            password = first
        }

        _ = try store.createVault(password: password, touchIDEnabled: false)
        store.appendAudit(AuditEvent(action: "unlock", keys: [], target: "init vault (cli)", allowed: true))
        print("已创建本地离线密钥库：\(store.vaultURL.path)")
    }

    private static func handleSet(args: [String], store: VaultStore) throws {
        var keyName: String?
        var value: String?
        var valueFromStdin = false
        var envName: String?
        var category: String?
        var tags: [String]?
        var note: String?
        var agentEnabled: Bool?
        var allowPlainRead: Bool?
        var allowedDomains: [String]?
        var requireApproval: Bool?

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--value":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--value 需要参数") }
                value = args[i]
            case "--value-stdin":
                valueFromStdin = true
            case "--env-name":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--env-name 需要参数") }
                let rawEnv = args[i].trimmingCharacters(in: .whitespacesAndNewlines)
                try KeyValidator.validateEnvName(rawEnv, allowEmpty: true)
                envName = rawEnv
            case "--category":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--category 需要参数") }
                category = args[i]
            case "--tag":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--tag 需要参数") }
                tags = (tags ?? []) + [args[i]]
            case "--note":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--note 需要参数") }
                note = args[i]
            case "--agent-enabled":
                agentEnabled = true
            case "--no-agent":
                agentEnabled = false
            case "--allow-plain":
                allowPlainRead = true
            case "--no-plain":
                allowPlainRead = false
            case "--domain":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--domain 需要参数") }
                allowedDomains = (allowedDomains ?? []) + [args[i]]
            case "--require-approval":
                requireApproval = true
            case "--no-approval":
                requireApproval = false
            default:
                if arg.hasPrefix("-") {
                    throw KeyBoxError.invalidArgument("未知选项：\(arg)")
                }
                if keyName == nil {
                    keyName = arg
                } else {
                    throw KeyBoxError.invalidArgument("多余参数：\(arg)")
                }
            }
            i += 1
        }

        guard let keyName else {
            throw KeyBoxError.invalidArgument("用法：keybox set <KEY> --value <VAL> [--category C] [--tag T] [--agent-enabled] [--allow-plain] [--domain D]")
        }
        try KeyValidator.validateKeyName(keyName)

        if valueFromStdin {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            var text = String(data: data, encoding: .utf8) ?? ""
            while text.hasSuffix("\n") || text.hasSuffix("\r") {
                text.removeLast()
            }
            value = text
        }

        let setPayload = BrokerSetPayload(
            key: keyName,
            value: value,
            envName: envName,
            category: category,
            tags: tags,
            note: note,
            agentEnabled: agentEnabled,
            allowPlainRead: allowPlainRead,
            allowedDomains: allowedDomains,
            requireApproval: requireApproval
        )

        // Try unlocked KeyBox.app broker first.
        let brokerReq = BrokerRequest(action: "set", keys: [keyName], setRequest: setPayload)
        if let response = BrokerClient.send(request: brokerReq, socketURL: store.brokerSocketURL) {
            if !response.ok {
                throw KeyBoxError.brokerError(response.error ?? "写入密钥失败")
            }
            if let out = response.stdout, !out.isEmpty {
                FileHandle.standardOutput.write(Data(out.utf8))
            }
            return
        }

        // Fallback: unlock vault directly in CLI and persist.
        var unlocked = try unlockVaultForCLI(store: store)
        if let existingIdx = unlocked.payload.entries.firstIndex(where: { $0.key == keyName }) {
            var existing = unlocked.payload.entries[existingIdx]
            guard existing.agentEnabled else {
                store.appendAudit(AuditEvent(action: "set", keys: [keyName], target: "overwrite denied", allowed: false, reason: "agentEnabled=false"))
                throw KeyBoxError.overwriteProtectedKey(keyName)
            }
            if existing.requireApproval {
                let reason = "确认允许更新密钥「\(keyName)」"
                do {
                    try KeychainHelper.authenticateWithTouchID(reason: reason)
                } catch {
                    store.appendAudit(AuditEvent(action: "set", keys: [keyName], target: "update", allowed: false, reason: "approval denied"))
                    throw KeyBoxError.approvalDenied(reason)
                }
            }
            if let value { existing.value = value }
            if let envName { existing.envName = envName }
            if let category { existing.category = category.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let tags { existing.tags = KeyValidator.normalizeTags(tags) }
            if let note { existing.note = note }
            if let agentEnabled { existing.agentEnabled = agentEnabled }
            if let allowPlainRead { existing.allowPlainRead = allowPlainRead }
            if let allowedDomains { existing.allowedDomains = KeyValidator.normalizeDomains(allowedDomains) }
            if let requireApproval { existing.requireApproval = requireApproval }
            existing.updatedAt = Date()
            unlocked.payload.entries[existingIdx] = existing
            try store.save(payload: unlocked.payload, key: unlocked.key, salt: unlocked.salt, iterations: unlocked.iterations)
            store.appendAudit(AuditEvent(action: "set", keys: [keyName], target: "update", allowed: true))
        } else {
            guard let value else {
                throw KeyBoxError.invalidArgument("新增密钥「\(keyName)」必须提供 --value 或 --value-stdin。")
            }
            let entry = SecretEntry(
                key: keyName,
                value: value,
                envName: envName ?? "",
                category: (category ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                tags: KeyValidator.normalizeTags(tags ?? []),
                note: note ?? "",
                agentEnabled: agentEnabled ?? false,
                allowPlainRead: allowPlainRead ?? false,
                allowedDomains: KeyValidator.normalizeDomains(allowedDomains ?? []),
                requireApproval: requireApproval ?? false
            )
            unlocked.payload.entries.append(entry)
            try store.save(payload: unlocked.payload, key: unlocked.key, salt: unlocked.salt, iterations: unlocked.iterations)
            store.appendAudit(AuditEvent(action: "set", keys: [keyName], target: "create", allowed: true))
        }
        print("已写入密钥：\(keyName)")
    }

    private static func handleGet(args: [String], store: VaultStore) throws {
        guard args.count == 1 else {
            throw KeyBoxError.invalidArgument("用法：keybox get <KEY>")
        }
        let keyName = args[0]

        // 1. Fast-fail metadata check against index.json.
        let index = try loadIndexOrThrow(store: store)
        guard let indexEntry = index.entries.first(where: { $0.key == keyName }) else {
            store.appendAudit(AuditEvent(action: "get", keys: [keyName], target: "plain read", allowed: false, reason: "key not found"))
            throw KeyBoxError.keyNotFound(keyName)
        }
        do {
            try SecurityPolicy.validatePlainRead(indexEntry: indexEntry)
        } catch {
            store.appendAudit(AuditEvent(action: "get", keys: [keyName], target: "plain read", allowed: false, reason: error.localizedDescription))
            throw error
        }

        // 2. Try unlocked KeyBox.app broker first.
        let brokerReq = BrokerRequest(action: "get", keys: [keyName])
        if let response = BrokerClient.send(request: brokerReq, socketURL: store.brokerSocketURL) {
            if !response.ok {
                throw KeyBoxError.brokerError(response.error ?? "读取密钥失败")
            }
            if let value = response.value {
                print(value)
            }
            return
        }

        // 3. Fallback: unlock directly in CLI.
        let unlocked = try unlockVaultForCLI(store: store)
        guard let entry = unlocked.payload.entries.first(where: { $0.key == keyName }) else {
            store.appendAudit(AuditEvent(action: "get", keys: [keyName], target: "plain read", allowed: false, reason: "key not found"))
            throw KeyBoxError.keyNotFound(keyName)
        }
        try SecurityPolicy.validatePlainRead(entry: entry)

        if entry.requireApproval {
            let reason = "确认允许明文读取密钥「\(keyName)」"
            do {
                try KeychainHelper.authenticateWithTouchID(reason: reason)
            } catch {
                store.appendAudit(AuditEvent(action: "get", keys: [keyName], target: "plain read", allowed: false, reason: "approval denied"))
                throw KeyBoxError.approvalDenied(reason)
            }
        }

        store.appendAudit(AuditEvent(action: "get", keys: [keyName], target: "plain read", allowed: true))
        print(entry.value)
    }

    // MARK: - Built-in Skill & CLI Installer

    private static func handleInstallSkill(args: [String]) throws {
        let targets = AgentIntegrationManager.defaultTargets()
        let execPath = AgentIntegrationManager.currentExecutablePath()

        var showStatus = false
        var installAll = false
        var withCLI = false
        var selectedIDs: Set<String> = []
        var customDir: String?

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--status":
                showStatus = true
            case "--all":
                installAll = true
                withCLI = true
            case "--with-cli":
                withCLI = true
            case "--antigravity", "--gemini":
                selectedIDs.insert("antigravity")
            case "--claude":
                selectedIDs.insert("claude")
            case "--codex":
                selectedIDs.insert("codex")
            case "--agents":
                selectedIDs.insert("agents")
            case "--cursor":
                selectedIDs.insert("cursor")
            case "--dir":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--dir 需要目录路径") }
                customDir = args[i]
            default:
                throw KeyBoxError.invalidArgument("未知选项：\(arg)")
            }
            i += 1
        }

        if showStatus || (!installAll && !withCLI && selectedIDs.isEmpty && customDir == nil) {
            let cliState = AgentIntegrationManager.cliStatus(executablePath: execPath)
            let cliLabel: String
            switch cliState {
            case .installed: cliLabel = "已就绪"
            case .pointsElsewhere(let p): cliLabel = "指向其他路径(\(p))"
            case .notInstalled: cliLabel = "未安装"
            }
            print("CLI (~/.local/bin/keybox): \(cliLabel)")
            let bundled = AgentIntegrationManager.loadBundledSkillData()
            for t in targets {
                let detected = AgentIntegrationManager.isDetected(t) ? "已检测" : "未检测"
                let stLabel: String
                if let bundled {
                    switch AgentIntegrationManager.status(for: t, bundledSkillData: bundled) {
                    case .upToDate: stLabel = "已安装（最新）"
                    case .outdated: stLabel = "有更新"
                    case .notInstalled: stLabel = "未安装"
                    }
                } else {
                    stLabel = "缺少内置 SKILL.md"
                }
                print("  \(t.name)\t[\(detected)]\t\(stLabel)\t\(t.subtitle)")
            }
            return
        }

        guard let bundledData = AgentIntegrationManager.loadBundledSkillData() else {
            throw KeyBoxError.ioError("未找到内置 SKILL.md。请确保 KeyBox.app 已正确打包。")
        }

        if withCLI {
            let link = try AgentIntegrationManager.installCLILink(executablePath: execPath)
            print("已链接 CLI：\(link.path) -> \(execPath)")
        }

        var targetsToInstall: [AgentTarget] = []
        if installAll {
            targetsToInstall = targets.filter { AgentIntegrationManager.isDetected($0) }
            if targetsToInstall.isEmpty {
                targetsToInstall = targets.filter { $0.id == "antigravity" || $0.id == "agents" }
            }
        } else if !selectedIDs.isEmpty {
            targetsToInstall = targets.filter { selectedIDs.contains($0.id) }
        }

        for target in targetsToInstall {
            try AgentIntegrationManager.installSkill(bundledSkillData: bundledData, to: target)
            print("已写入 \(target.name)：\(target.skillFileURL.path)")
        }

        if let customDir {
            let baseURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            let dirURL = URL(fileURLWithPath: (customDir as NSString).expandingTildeInPath, relativeTo: baseURL).standardizedFileURL
            let dest = try AgentIntegrationManager.installSkill(bundledSkillData: bundledData, toCustomDirectory: dirURL)
            print("已写入自定义目录：\(dest.path)")
        }
    }

    // MARK: - Batch Import Command

    private static func handleImportEnv(args: [String], store: VaultStore) throws {
        var filePath: String?
        var category = ""
        var tags: [String] = []
        var prefix = ""
        var note = ""
        var agentEnabled = true
        var allowPlainRead = false
        var requireApproval = false
        var templateOutputPath: String?

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--category":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--category 需要参数") }
                category = args[i]
            case "--tag":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--tag 需要参数") }
                tags.append(args[i])
            case "--prefix":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--prefix 需要参数") }
                prefix = args[i]
            case "--note":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--note 需要参数") }
                note = args[i]
            case "--agent-enabled":
                agentEnabled = true
            case "--no-agent":
                agentEnabled = false
            case "--allow-plain":
                allowPlainRead = true
            case "--no-plain":
                allowPlainRead = false
            case "--require-approval":
                requireApproval = true
            case "--no-approval":
                requireApproval = false
            case "--generate-template":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--generate-template 需要输出路径") }
                templateOutputPath = args[i]
            default:
                if arg.hasPrefix("-") {
                    throw KeyBoxError.invalidArgument("未知选项：\(arg)")
                }
                if filePath == nil {
                    filePath = arg
                } else {
                    throw KeyBoxError.invalidArgument("多余参数：\(arg)")
                }
            }
            i += 1
        }

        guard let filePath else {
            throw KeyBoxError.invalidArgument("用法：keybox import-env <FILE> [--category C] [--tag T]... [--prefix P] [--agent-enabled] [--generate-template .env.tpl]")
        }

        let baseURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let inputURL = URL(fileURLWithPath: (filePath as NSString).expandingTildeInPath, relativeTo: baseURL).standardizedFileURL
        let rawContent: String
        do {
            rawContent = try String(contentsOf: inputURL, encoding: .utf8)
        } catch {
            throw KeyBoxError.ioError("读取文件失败（\(inputURL.path)）：\(error.localizedDescription)")
        }

        let parsedLines = DotEnvEngine.parseEnvLines(rawContent)
        var items: [BrokerImportEnvItem] = []
        var templateLines: [String] = []
        var indexByKey: [String: Int] = [:]

        for line in parsedLines {
            if let envName = line.envName, let value = line.value {
                let keyName = DotEnvEngine.makeKeyName(prefix: prefix, envName: envName)
                try KeyValidator.validateKeyName(keyName)
                let item = BrokerImportEnvItem(key: keyName, envName: envName, value: value)
                if let existingIdx = indexByKey[keyName] {
                    items[existingIdx] = item
                } else {
                    indexByKey[keyName] = items.count
                    items.append(item)
                }
                templateLines.append("\(envName)={{\(keyName)}}")
            } else {
                templateLines.append(line.rawLine)
            }
        }

        guard !items.isEmpty else {
            throw KeyBoxError.invalidArgument("文件中未解析到任何合法的 KEY=VALUE 变量：\(inputURL.path)")
        }

        let cleanedCat = category.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedTags = KeyValidator.normalizeTags(tags)
        let payload = BrokerImportEnvPayload(
            items: items,
            category: cleanedCat,
            tags: cleanedTags,
            note: note,
            agentEnabled: agentEnabled,
            allowPlainRead: allowPlainRead,
            requireApproval: requireApproval
        )

        // 1. Try unlocked KeyBox.app broker first (single IPC call, zero prompts).
        let brokerReq = BrokerRequest(
            action: "import-env",
            keys: items.map(\.key),
            importEnvRequest: payload
        )
        if let response = BrokerClient.send(request: brokerReq, socketURL: store.brokerSocketURL) {
            if !response.ok {
                throw KeyBoxError.brokerError(response.error ?? "批量导入失败")
            }
            if let out = response.stdout, !out.isEmpty {
                FileHandle.standardOutput.write(Data(out.utf8))
            }
        } else {
            // 2. Fallback: unlock vault ONCE and save ONCE atomically.
            var unlocked = try unlockVaultForCLI(store: store)
            var created = 0
            var updated = 0
            var skipped: [String] = []
            var touchedKeys: [String] = []

            for item in items {
                if let idx = unlocked.payload.entries.firstIndex(where: { $0.key == item.key }) {
                    var existing = unlocked.payload.entries[idx]
                    guard existing.agentEnabled else {
                        skipped.append(item.key)
                        continue
                    }
                    existing.value = item.value
                    if !item.envName.isEmpty { existing.envName = item.envName }
                    if !cleanedCat.isEmpty { existing.category = cleanedCat }
                    if !cleanedTags.isEmpty { existing.tags = cleanedTags }
                    if !note.isEmpty { existing.note = note }
                    existing.agentEnabled = agentEnabled
                    existing.allowPlainRead = allowPlainRead
                    existing.requireApproval = requireApproval
                    existing.updatedAt = Date()
                    unlocked.payload.entries[idx] = existing
                    updated += 1
                    touchedKeys.append(item.key)
                } else {
                    unlocked.payload.entries.append(SecretEntry(
                        key: item.key,
                        value: item.value,
                        envName: item.envName,
                        category: cleanedCat,
                        tags: cleanedTags,
                        note: note,
                        agentEnabled: agentEnabled,
                        allowPlainRead: allowPlainRead,
                        requireApproval: requireApproval
                    ))
                    created += 1
                    touchedKeys.append(item.key)
                }
            }

            try store.save(payload: unlocked.payload, key: unlocked.key, salt: unlocked.salt, iterations: unlocked.iterations)
            store.appendAudit(AuditEvent(
                action: "import-env",
                keys: touchedKeys.sorted(),
                target: inputURL.lastPathComponent,
                allowed: true,
                reason: "created:\(created), updated:\(updated), skipped:\(skipped.count)"
            ))
            var msg = "批量导入完成：新增 \(created) 条，更新 \(updated) 条"
            if !skipped.isEmpty {
                msg += "，跳过受保护条目 \(skipped.count) 条（\(skipped.joined(separator: ", "))）"
            }
            print(msg)
        }

        if let templateOutputPath {
            let tplURL = URL(fileURLWithPath: (templateOutputPath as NSString).expandingTildeInPath, relativeTo: baseURL).standardizedFileURL
            let tplContent = templateLines.joined(separator: "\n") + "\n"
            try Data(tplContent.utf8).write(to: tplURL, options: [.atomic])
            print("已生成无明文模板：\(tplURL.path)")
        }
    }

    // MARK: - DotEnv Generation Command

    private static func handleDotEnv(args: [String], store: VaultStore) throws {
        var outputPath: String?
        var explicitMappings: [DotEnvMapping] = []
        var keyNames: [String] = []
        var categories: [String] = []
        var tags: [String] = []
        var templatePath: String?
        var merge = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "-o", "--output":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--output 需要文件路径") }
                outputPath = args[i]
            case "--map":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--map 需要 ENV=KEY 格式") }
                let pair = args[i]
                guard let eq = pair.firstIndex(of: "=") else {
                    throw KeyBoxError.invalidArgument("--map 格式应为 ENV_NAME=KEY_NAME，收到：\(pair)")
                }
                let envName = String(pair[..<eq]).trimmingCharacters(in: .whitespaces)
                let keyName = String(pair[pair.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                try KeyValidator.validateEnvName(envName, allowEmpty: false)
                guard !keyName.isEmpty else {
                    throw KeyBoxError.invalidArgument("--map Key 名不能为空：\(pair)")
                }
                explicitMappings.append(DotEnvMapping(envName: envName, keyName: keyName))
            case "--key":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--key 需要密钥名称") }
                keyNames.append(args[i])
            case "--category":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--category 需要分类名") }
                categories.append(args[i])
            case "--tag":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--tag 需要标签名") }
                tags.append(args[i])
            case "-i", "--template":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--template 需要模板文件路径") }
                templatePath = args[i]
            case "--merge":
                merge = true
            default:
                throw KeyBoxError.invalidArgument("未知选项：\(arg)")
            }
            i += 1
        }

        guard let outputPath, !outputPath.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw KeyBoxError.invalidArgument("请使用 -o / --output 指定要生成的 .env 文件路径。")
        }

        let expandedOut = (outputPath as NSString).expandingTildeInPath
        let baseURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let outputURL = URL(fileURLWithPath: expandedOut, relativeTo: baseURL).standardizedFileURL

        let index = try loadIndexOrThrow(store: store)

        var templateContent: String?
        if let templatePath {
            let expandedTpl = (templatePath as NSString).expandingTildeInPath
            let tplURL = URL(fileURLWithPath: expandedTpl, relativeTo: baseURL).standardizedFileURL
            do {
                templateContent = try String(contentsOf: tplURL, encoding: .utf8)
            } catch {
                throw KeyBoxError.ioError("读取模板文件失败（\(tplURL.path)）：\(error.localizedDescription)")
            }
        }

        var mappings: [DotEnvMapping] = []
        if templateContent == nil {
            // 1. Batch selections (agent-enabled entries only).
            for cat in categories {
                for entry in index.entries where entry.agentEnabled && entry.category.caseInsensitiveCompare(cat) == .orderedSame {
                    mappings.append(DotEnvMapping(envName: entry.resolvedEnvName, keyName: entry.key))
                }
            }
            for tag in tags {
                for entry in index.entries where entry.agentEnabled && entry.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                    mappings.append(DotEnvMapping(envName: entry.resolvedEnvName, keyName: entry.key))
                }
            }
            // 2. --key uses each entry's configured default envName.
            for keyName in keyNames {
                guard let entry = index.entries.first(where: { $0.key == keyName }) else {
                    store.appendAudit(AuditEvent(action: "dotenv", keys: [keyName], target: outputURL.path, allowed: false, reason: "key not found"))
                    throw KeyBoxError.keyNotFound(keyName)
                }
                mappings.append(DotEnvMapping(envName: entry.resolvedEnvName, keyName: entry.key))
            }
            // 3. Explicit --map ENV=KEY overrides or adds mappings.
            mappings.append(contentsOf: explicitMappings)

            // Deduplicate by envName keeping the last definition.
            var deduped: [DotEnvMapping] = []
            for m in mappings {
                if let idx = deduped.firstIndex(where: { $0.envName == m.envName }) {
                    deduped[idx] = m
                } else {
                    deduped.append(m)
                }
            }
            mappings = deduped
        }

        let requiredKeys: [String]
        if let templateContent {
            requiredKeys = DotEnvEngine.extractTemplateKeys(from: templateContent)
        } else {
            requiredKeys = Array(Set(mappings.map(\.keyName))).sorted()
        }

        guard !requiredKeys.isEmpty else {
            throw KeyBoxError.invalidArgument("未匹配到任何密钥。请通过 --map / --key / --category / --tag / --template 指定。")
        }

        var needsApproval = false
        for keyName in requiredKeys {
            guard let entry = index.entries.first(where: { $0.key == keyName }) else {
                store.appendAudit(AuditEvent(action: "dotenv", keys: requiredKeys, target: outputURL.path, allowed: false, reason: "key not found"))
                throw KeyBoxError.keyNotFound(keyName)
            }
            do {
                try SecurityPolicy.validateAgentAccess(indexEntry: entry)
            } catch {
                store.appendAudit(AuditEvent(action: "dotenv", keys: requiredKeys, target: outputURL.path, allowed: false, reason: error.localizedDescription))
                throw error
            }
            if entry.requireApproval {
                needsApproval = true
            }
        }

        let payload = BrokerDotEnvPayload(
            outputPath: outputURL.path,
            mappings: mappings,
            templateContent: templateContent,
            merge: merge
        )
        let brokerReq = BrokerRequest(action: "dotenv", keys: requiredKeys, dotEnvRequest: payload)
        if let response = BrokerClient.send(request: brokerReq, socketURL: store.brokerSocketURL) {
            if !response.ok {
                throw KeyBoxError.brokerError(response.error ?? "生成 .env 失败")
            }
            if let out = response.stdout, !out.isEmpty {
                FileHandle.standardOutput.write(Data(out.utf8))
            }
            return
        }

        // Fallback: unlock directly in CLI.
        let unlocked = try unlockVaultForCLI(store: store)
        if needsApproval {
            let reason = "确认允许使用密钥 [\(requiredKeys.joined(separator: ", "))] 生成 .env 文件：\(outputURL.path)"
            do {
                try KeychainHelper.authenticateWithTouchID(reason: reason)
            } catch {
                store.appendAudit(AuditEvent(action: "dotenv", keys: requiredKeys, target: outputURL.path, allowed: false, reason: "approval denied"))
                throw KeyBoxError.approvalDenied(reason)
            }
        }

        var secrets: [String: String] = [:]
        for keyName in requiredKeys {
            guard let entry = unlocked.payload.entries.first(where: { $0.key == keyName }) else {
                store.appendAudit(AuditEvent(action: "dotenv", keys: requiredKeys, target: outputURL.path, allowed: false, reason: "key not found"))
                throw KeyBoxError.keyNotFound(keyName)
            }
            try SecurityPolicy.validateAgentAccess(entry: entry)
            secrets[keyName] = entry.value
        }

        let rendered: String
        let writtenVarNames: [String]
        if let templateContent {
            rendered = try DotEnvEngine.renderTemplate(templateContent, secrets: secrets)
            writtenVarNames = DotEnvEngine.parseEnvFile(rendered).map(\.name)
        } else {
            let existingContent = (merge && FileManager.default.fileExists(atPath: outputURL.path))
                ? try? String(contentsOf: outputURL, encoding: .utf8)
                : nil
            rendered = try DotEnvEngine.renderEntries(
                mappings: mappings,
                secrets: secrets,
                existingContent: existingContent,
                merge: merge
            )
            writtenVarNames = mappings.map(\.envName)
        }

        try DotEnvEngine.writeDotEnvFile(content: rendered, to: outputURL)
        store.appendAudit(AuditEvent(action: "dotenv", keys: requiredKeys, target: outputURL.path, allowed: true, reason: merge ? "merge" : "write"))
        print("已生成 \(outputURL.path)（权限 0600，变量：\(writtenVarNames.joined(separator: ", "))）")
    }

    // MARK: - Blind Injection Commands

    private static func handleRun(args: [String], store: VaultStore) throws -> Int32 {
        var requestedKeys: [String] = []
        var explicitMappings: [EnvMapping] = []
        var categories: [String] = []
        var tags: [String] = []
        var envFilePath: String?
        var command: [String] = []
        var seenSeparator = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            if seenSeparator {
                command.append(arg)
                i += 1
                continue
            }
            switch arg {
            case "--":
                seenSeparator = true
            case "--key":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--key 需要密钥名称") }
                requestedKeys.append(args[i])
            case "--env":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--env 需要 ENV=KEY 格式") }
                let pair = args[i]
                guard let eq = pair.firstIndex(of: "=") else {
                    throw KeyBoxError.invalidArgument("--env 格式应为 ENV_NAME=KEY_NAME，收到：\(pair)")
                }
                let envName = String(pair[..<eq]).trimmingCharacters(in: .whitespaces)
                let keyName = String(pair[pair.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                try KeyValidator.validateEnvName(envName, allowEmpty: false)
                guard !keyName.isEmpty else {
                    throw KeyBoxError.invalidArgument("--env Key 名不能为空：\(pair)")
                }
                explicitMappings.append(EnvMapping(envName: envName, keyName: keyName))
            case "--category":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--category 需要分类名") }
                categories.append(args[i])
            case "--tag":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--tag 需要标签名") }
                tags.append(args[i])
            case "--env-file":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--env-file 需要模板文件路径") }
                envFilePath = args[i]
            default:
                throw KeyBoxError.invalidArgument("未知参数：\(arg)。请使用 `--` 分隔要执行的命令。")
            }
            i += 1
        }

        guard !command.isEmpty else {
            throw KeyBoxError.invalidArgument("缺少要执行的命令。用法：keybox run --key <KEY> -- <command> [args...]")
        }

        let targetDesc = command.joined(separator: " ")
        let index = try loadIndexOrThrow(store: store)

        var envFileContent: String?
        if let envFilePath {
            let expanded = (envFilePath as NSString).expandingTildeInPath
            let baseURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            let url = URL(fileURLWithPath: expanded, relativeTo: baseURL).standardizedFileURL
            do {
                envFileContent = try String(contentsOf: url, encoding: .utf8)
            } catch {
                throw KeyBoxError.ioError("读取模板文件失败（\(url.path)）：\(error.localizedDescription)")
            }
        }

        var envMappings: [EnvMapping] = []
        if let envFileContent {
            _ = DotEnvEngine.extractTemplateKeys(from: envFileContent)
        } else {
            for cat in categories {
                for entry in index.entries where entry.agentEnabled && entry.category.caseInsensitiveCompare(cat) == .orderedSame {
                    envMappings.append(EnvMapping(envName: entry.resolvedEnvName, keyName: entry.key))
                }
            }
            for tag in tags {
                for entry in index.entries where entry.agentEnabled && entry.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                    envMappings.append(EnvMapping(envName: entry.resolvedEnvName, keyName: entry.key))
                }
            }
            for keyName in requestedKeys {
                if let entry = index.entries.first(where: { $0.key == keyName }) {
                    envMappings.append(EnvMapping(envName: entry.resolvedEnvName, keyName: entry.key))
                } else {
                    envMappings.append(EnvMapping(envName: keyName, keyName: keyName))
                }
            }
            envMappings.append(contentsOf: explicitMappings)
        }

        let uniqueKeys: [String]
        if let envFileContent {
            uniqueKeys = DotEnvEngine.extractTemplateKeys(from: envFileContent)
        } else {
            uniqueKeys = Array(Set(envMappings.map(\.keyName))).sorted()
        }

        guard !uniqueKeys.isEmpty || envFileContent != nil else {
            throw KeyBoxError.invalidArgument("请至少通过 --key、--env、--category、--tag 或 --env-file 指定密钥。")
        }

        // 1. Fast-fail metadata policy check before touching vault or broker.
        var needsApproval = false
        for keyName in uniqueKeys {
            guard let entry = index.entries.first(where: { $0.key == keyName }) else {
                store.appendAudit(AuditEvent(action: "run", keys: uniqueKeys, target: targetDesc, allowed: false, reason: "key not found"))
                throw KeyBoxError.keyNotFound(keyName)
            }
            do {
                try SecurityPolicy.validateAgentAccess(indexEntry: entry)
            } catch {
                store.appendAudit(AuditEvent(action: "run", keys: uniqueKeys, target: targetDesc, allowed: false, reason: error.localizedDescription))
                throw error
            }
            if entry.requireApproval {
                needsApproval = true
            }
        }

        // 2. Try unlocked KeyBox.app broker socket first.
        let brokerReq = BrokerRequest(
            action: "run",
            keys: uniqueKeys,
            envMappings: envFileContent == nil ? envMappings : nil,
            envFileContent: envFileContent,
            command: command
        )
        if let response = BrokerClient.send(request: brokerReq, socketURL: store.brokerSocketURL) {
            if let out = response.stdout, !out.isEmpty {
                FileHandle.standardOutput.write(Data(out.utf8))
            }
            if let err = response.stderr, !err.isEmpty {
                FileHandle.standardError.write(Data(err.utf8))
            }
            if !response.ok {
                throw KeyBoxError.brokerError(response.error ?? "执行失败")
            }
            return response.exitCode ?? 0
        }

        // 3. Fallback: unlock vault directly in CLI (Touch ID or interactive TTY master password).
        let unlocked = try unlockVaultForCLI(store: store)
        let payload = unlocked.payload
        if needsApproval {
            let reason = "确认允许 Agent 使用密钥 [\(uniqueKeys.joined(separator: ", "))] 执行命令：\(targetDesc)"
            do {
                try KeychainHelper.authenticateWithTouchID(reason: reason)
            } catch {
                store.appendAudit(AuditEvent(action: "run", keys: uniqueKeys, target: targetDesc, allowed: false, reason: "approval denied"))
                throw KeyBoxError.approvalDenied(reason)
            }
        }

        var secrets: [String: String] = [:]
        for keyName in uniqueKeys {
            guard let entry = payload.entries.first(where: { $0.key == keyName }) else {
                store.appendAudit(AuditEvent(action: "run", keys: uniqueKeys, target: targetDesc, allowed: false, reason: "key not found"))
                throw KeyBoxError.keyNotFound(keyName)
            }
            try SecurityPolicy.validateAgentAccess(entry: entry)
            secrets[keyName] = entry.value
        }

        var literalEnv: [String: String] = [:]
        if let envFileContent {
            let rendered = try DotEnvEngine.renderTemplate(envFileContent, secrets: secrets)
            for item in DotEnvEngine.parseEnvFile(rendered) {
                literalEnv[item.name] = item.value
            }
        }

        let finalMappings = envFileContent == nil ? envMappings : []
        let result = try BlindExecutor.runCommand(command: command, envMappings: finalMappings, secrets: secrets, literalEnv: literalEnv)
        let redactedTarget = SecretRedactor.redact(targetDesc, secrets: secrets)
        store.appendAudit(AuditEvent(action: "run", keys: uniqueKeys, target: redactedTarget, allowed: true, reason: "exit:\(result.exitCode)"))

        if !result.stdout.isEmpty {
            FileHandle.standardOutput.write(Data(result.stdout.utf8))
        }
        if !result.stderr.isEmpty {
            FileHandle.standardError.write(Data(result.stderr.utf8))
        }
        return result.exitCode
    }

    private static func handleFetch(args: [String], store: VaultStore) throws -> Int32 {
        var urlString: String?
        var keys: [String] = []
        var method = "GET"
        var headers: [HTTPHeaderPair] = []
        var body: String?
        var allowHTTPLocalhost = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--key":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--key 需要密钥名称") }
                keys.append(args[i])
            case "--method", "-X":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--method 需要 HTTP 方法") }
                method = args[i].uppercased()
            case "--header", "-H":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--header 需要 \"Name: Value\"") }
                let raw = args[i]
                guard let colon = raw.firstIndex(of: ":") else {
                    throw KeyBoxError.invalidArgument("Header 格式应为 \"Name: Value\"，收到：\(raw)")
                }
                let name = String(raw[..<colon]).trimmingCharacters(in: .whitespaces)
                let value = String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else {
                    throw KeyBoxError.invalidArgument("Header 名称不能为空")
                }
                headers.append(HTTPHeaderPair(name: name, value: value))
            case "--data", "-d":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--data 需要请求体内容") }
                body = args[i]
            case "--data-file":
                i += 1
                guard i < args.count else { throw KeyBoxError.invalidArgument("--data-file 需要文件路径") }
                let path = (args[i] as NSString).expandingTildeInPath
                body = try String(contentsOfFile: path, encoding: .utf8)
            case "--allow-http-localhost":
                allowHTTPLocalhost = true
            default:
                if arg.hasPrefix("-") {
                    throw KeyBoxError.invalidArgument("未知选项：\(arg)")
                }
                if urlString == nil {
                    urlString = arg
                } else {
                    throw KeyBoxError.invalidArgument("多余参数：\(arg)")
                }
            }
            i += 1
        }

        guard let urlString, let url = URL(string: urlString) else {
            throw KeyBoxError.invalidArgument("用法：keybox fetch <URL> --key <KEY>... [--method GET] [--header \"Name: Value\"] [--data ...]")
        }
        let uniqueKeys = Array(Set(keys)).sorted()
        guard !uniqueKeys.isEmpty else {
            throw KeyBoxError.invalidArgument("请至少通过 --key 指定一个密钥。")
        }
        let targetDesc = "\(method) \(url.host ?? urlString)"

        // 1. Fast-fail metadata policy check against index.json.
        let index = try loadIndexOrThrow(store: store)
        var indexEntries: [IndexEntry] = []
        var needsApproval = false
        for keyName in uniqueKeys {
            guard let entry = index.entries.first(where: { $0.key == keyName }) else {
                store.appendAudit(AuditEvent(action: "fetch", keys: uniqueKeys, target: targetDesc, allowed: false, reason: "key not found"))
                throw KeyBoxError.keyNotFound(keyName)
            }
            indexEntries.append(entry)
            if entry.requireApproval {
                needsApproval = true
            }
        }
        do {
            try SecurityPolicy.validateFetchURL(url, forIndexEntries: indexEntries, allowHTTPLocalhost: allowHTTPLocalhost)
        } catch {
            store.appendAudit(AuditEvent(action: "fetch", keys: uniqueKeys, target: targetDesc, allowed: false, reason: error.localizedDescription))
            throw error
        }

        // 2. Try unlocked KeyBox.app broker socket first.
        let fetchPayload = BrokerFetchPayload(
            url: urlString,
            method: method,
            headers: headers,
            body: body,
            allowHTTPLocalhost: allowHTTPLocalhost
        )
        let brokerReq = BrokerRequest(action: "fetch", keys: uniqueKeys, fetchRequest: fetchPayload)
        if let response = BrokerClient.send(request: brokerReq, socketURL: store.brokerSocketURL) {
            if !response.ok {
                throw KeyBoxError.brokerError(response.error ?? "代理请求失败")
            }
            if let out = response.stdout, !out.isEmpty {
                FileHandle.standardOutput.write(Data(out.utf8))
            }
            let status = response.statusCode ?? 200
            return (200...399).contains(status) ? 0 : 1
        }

        // 3. Fallback: unlock directly in CLI.
        let unlocked = try unlockVaultForCLI(store: store)
        let payload = unlocked.payload
        if needsApproval {
            let reason = "允许 Agent 使用密钥 [\(uniqueKeys.joined(separator: ", "))] 请求 \(targetDesc)"
            do {
                try KeychainHelper.authenticateWithTouchID(reason: reason)
            } catch {
                store.appendAudit(AuditEvent(action: "fetch", keys: uniqueKeys, target: targetDesc, allowed: false, reason: "approval denied"))
                throw KeyBoxError.approvalDenied(reason)
            }
        }

        var entries: [SecretEntry] = []
        var secrets: [String: String] = [:]
        for keyName in uniqueKeys {
            guard let entry = payload.entries.first(where: { $0.key == keyName }) else {
                store.appendAudit(AuditEvent(action: "fetch", keys: uniqueKeys, target: targetDesc, allowed: false, reason: "key not found"))
                throw KeyBoxError.keyNotFound(keyName)
            }
            entries.append(entry)
            secrets[keyName] = entry.value
        }

        let result = try BlindExecutor.performFetch(
            url: url,
            method: method,
            headers: headers,
            body: body,
            secrets: secrets,
            allowedEntries: entries,
            allowHTTPLocalhost: allowHTTPLocalhost
        )
        store.appendAudit(AuditEvent(action: "fetch", keys: uniqueKeys, target: targetDesc, allowed: true, reason: "HTTP \(result.statusCode)"))

        if !result.body.isEmpty {
            FileHandle.standardOutput.write(Data(result.body.utf8))
        }
        return (200...399).contains(result.statusCode) ? 0 : 1
    }

    private static func unlockVaultForCLI(
        store: VaultStore
    ) throws -> (payload: VaultPayload, key: SymmetricKey, salt: Data, iterations: Int, usedTouchID: Bool) {
        let account = store.keychainAccount
        if KeychainHelper.hasStoredKey(account: account) {
            do {
                let rawKey = try KeychainHelper.loadMasterKey(account: account, reason: "解锁 KeyBox 本地密钥库以执行盲注操作")
                let unlocked = try store.unlock(rawKey: rawKey)
                return (unlocked.payload, unlocked.key, unlocked.salt, unlocked.iterations, true)
            } catch {
                // If user cancelled Touch ID or reading failed, fall through to TTY if possible or rethrow.
                if isatty(STDIN_FILENO) == 0 {
                    throw error
                }
            }
        }

        guard isatty(STDIN_FILENO) != 0 else {
            throw KeyBoxError.nonInteractiveUnlockRequired
        }

        guard let cPassword = getpass("请输入 KeyBox 主密码: ") else {
            throw KeyBoxError.invalidPassword
        }
        let password = String(cString: cPassword)
        let unlocked = try store.unlock(password: password)
        return (unlocked.payload, unlocked.key, unlocked.salt, unlocked.iterations, false)
    }
}
