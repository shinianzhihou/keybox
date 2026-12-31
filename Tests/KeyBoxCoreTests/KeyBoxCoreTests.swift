import Foundation
import XCTest
@testable import KeyBoxCore

final class KeyBoxCoreTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keybox-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testVaultRoundtripAndMetadataOnlyIndex() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(baseDirectory: dir)
        let secretValue = "sk-super-secret-value-987654321"
        let created = try store.createVault(password: "correct horse battery staple", touchIDEnabled: false, iterations: 10_000)

        var payload = created.payload
        payload.entries.append(
            SecretEntry(
                key: "OPENAI_API_KEY",
                value: secretValue,
                category: "AI",
                tags: ["prod", "llm"],
                note: "Main dev key",
                agentEnabled: true,
                allowedDomains: ["api.openai.com"],
                requireApproval: true
            )
        )
        try store.save(payload: payload, key: created.key, salt: created.salt, iterations: created.iterations)

        // Wrong password must fail
        XCTAssertThrowsError(try store.unlock(password: "wrong password"))

        // Correct password unlocks and restores exact entry
        let unlocked = try store.unlock(password: "correct horse battery staple")
        XCTAssertEqual(unlocked.payload.entries.count, 1)
        XCTAssertEqual(unlocked.payload.entries[0].key, "OPENAI_API_KEY")
        XCTAssertEqual(unlocked.payload.entries[0].value, secretValue)
        XCTAssertEqual(unlocked.payload.entries[0].category, "AI")
        XCTAssertEqual(unlocked.payload.entries[0].tags, ["prod", "llm"])
        XCTAssertEqual(unlocked.payload.entries[0].allowedDomains, ["api.openai.com"])
        XCTAssertTrue(unlocked.payload.entries[0].requireApproval)

        // Raw vault.enc must NOT contain plaintext secret
        let rawVault = try String(contentsOf: store.vaultURL, encoding: .utf8)
        XCTAssertFalse(rawVault.contains(secretValue))

        // Metadata-only index.json must contain metadata and NEVER the secret value
        let rawIndex = try String(contentsOf: store.indexURL, encoding: .utf8)
        XCTAssertTrue(rawIndex.contains("OPENAI_API_KEY"))
        XCTAssertTrue(rawIndex.contains("api.openai.com"))
        XCTAssertFalse(rawIndex.contains(secretValue))

        // Unlock with raw symmetric key (Touch ID flow)
        let rawKeyData = CryptoEngine.symmetricKeyData(created.key)
        let unlockedByKey = try store.unlock(rawKey: rawKeyData)
        XCTAssertEqual(unlockedByKey.payload.entries[0].value, secretValue)
    }

    func testDomainWhitelistMatching() throws {
        // Exact matches
        XCTAssertTrue(SecurityPolicy.matchesDomain(host: "api.openai.com", pattern: "api.openai.com"))
        XCTAssertTrue(SecurityPolicy.matchesDomain(host: "API.OPENAI.COM.", pattern: "api.openai.com"))
        XCTAssertFalse(SecurityPolicy.matchesDomain(host: "evil.com", pattern: "api.openai.com"))

        // Wildcard matches
        XCTAssertTrue(SecurityPolicy.matchesDomain(host: "api.github.com", pattern: "*.github.com"))
        XCTAssertTrue(SecurityPolicy.matchesDomain(host: "a.b.github.com", pattern: "*.github.com"))
        XCTAssertFalse(SecurityPolicy.matchesDomain(host: "github.com", pattern: "*.github.com"))
        XCTAssertFalse(SecurityPolicy.matchesDomain(host: "evilgithub.com", pattern: "*.github.com"))
        XCTAssertFalse(SecurityPolicy.matchesDomain(host: "api.github.com.evil.com", pattern: "*.github.com"))

        let entry = SecretEntry(
            key: "GH_TOKEN",
            value: "ghp_1234567890",
            agentEnabled: true,
            allowedDomains: ["*.github.com"]
        )

        // Allowed HTTPS URL
        XCTAssertNoThrow(
            try SecurityPolicy.validateFetchURL(URL(string: "https://api.github.com/user")!, for: [entry], allowHTTPLocalhost: false)
        )

        // Rejects HTTP by default
        XCTAssertThrowsError(
            try SecurityPolicy.validateFetchURL(URL(string: "http://api.github.com/user")!, for: [entry], allowHTTPLocalhost: false)
        )

        // Rejects disallowed domain
        XCTAssertThrowsError(
            try SecurityPolicy.validateFetchURL(URL(string: "https://evil.com/steal")!, for: [entry], allowHTTPLocalhost: false)
        )

        // Allows localhost HTTP only when explicitly permitted AND whitelisted
        let localEntry = SecretEntry(
            key: "LOCAL_KEY",
            value: "local-secret-12345",
            agentEnabled: true,
            allowedDomains: ["127.0.0.1"]
        )
        XCTAssertThrowsError(
            try SecurityPolicy.validateFetchURL(URL(string: "http://127.0.0.1:8080/test")!, for: [localEntry], allowHTTPLocalhost: false)
        )
        XCTAssertNoThrow(
            try SecurityPolicy.validateFetchURL(URL(string: "http://127.0.0.1:8080/test")!, for: [localEntry], allowHTTPLocalhost: true)
        )
    }

    func testAgentAccessDeniedWhenDisabled() {
        let disabled = SecretEntry(key: "MASTER_DB_PASSWORD", value: "secret1234", agentEnabled: false, allowedDomains: ["db.example.com"])
        XCTAssertThrowsError(try SecurityPolicy.validateAgentAccess(entry: disabled))
        XCTAssertThrowsError(
            try SecurityPolicy.validateFetchURL(URL(string: "https://db.example.com")!, for: [disabled], allowHTTPLocalhost: false)
        )
    }

    func testSecretRedactorVariants() {
        let raw = "sk-abc+def/123=456"
        let rfc3986 = raw.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"))!
        let base64 = Data(raw.utf8).base64EncodedString()

        let text = "raw=\(raw) enc=\(rfc3986) b64=\(base64) ok=hello"
        let redacted = SecretRedactor.redact(text, secrets: ["MY_KEY": raw])

        XCTAssertFalse(redacted.contains(raw))
        XCTAssertFalse(redacted.contains(rfc3986))
        XCTAssertFalse(redacted.contains(base64))
        XCTAssertTrue(redacted.contains("[REDACTED:MY_KEY]"))
        XCTAssertTrue(redacted.contains("ok=hello"))
    }

    func testBlindExecutorInjectsAndRedacts() throws {
        let secret = "kb-secret-token-xyz-999"
        let result = try BlindExecutor.runCommand(
            command: ["/bin/sh", "-c", "test \"$API_KEY\" = \"\(secret)\" && echo \"MATCH:$API_KEY\" && echo \"ERR:$API_KEY\" >&2"],
            envMappings: [EnvMapping(envName: "API_KEY", keyName: "MY_API_KEY")],
            secrets: ["MY_API_KEY": secret]
        )

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.stdout.contains("MATCH:[REDACTED:MY_API_KEY]"))
        XCTAssertFalse(result.stdout.contains(secret))
        XCTAssertTrue(result.stderr.contains("ERR:[REDACTED:MY_API_KEY]"))
        XCTAssertFalse(result.stderr.contains(secret))
    }

    func testPlaceholderInjectionRejectsUnknownKey() {
        XCTAssertThrowsError(
            try BlindExecutor.injectPlaceholders(into: "Bearer {{UNKNOWN_KEY}}", secrets: ["KNOWN_KEY": "abc12345"])
        )
        let injected = try? BlindExecutor.injectPlaceholders(into: "Bearer {{KNOWN_KEY}}", secrets: ["KNOWN_KEY": "abc12345"])
        XCTAssertEqual(injected, "Bearer abc12345")
    }

    func testPlainReadPolicyAndBackwardCompatibility() throws {
        // Legacy JSON without `allowPlainRead` must decode with default false
        let legacyJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "key": "LEGACY_KEY",
          "value": "legacy_val",
          "category": "Legacy",
          "tags": [],
          "note": "",
          "agentEnabled": true,
          "allowedDomains": [],
          "requireApproval": false,
          "createdAt": "2026-01-01T00:00:00Z",
          "updatedAt": "2026-01-01T00:00:00Z"
        }
        """
        let decoded = try KeyBoxJSON.makeDecoder().decode(SecretEntry.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.allowPlainRead)
        XCTAssertThrowsError(try SecurityPolicy.validatePlainRead(entry: decoded))

        let disabledAgent = SecretEntry(key: "LOCKED", value: "v", agentEnabled: false, allowPlainRead: true)
        XCTAssertThrowsError(try SecurityPolicy.validatePlainRead(entry: disabledAgent))

        let allowed = SecretEntry(key: "test_key", value: "test_values", agentEnabled: true, allowPlainRead: true)
        XCTAssertNoThrow(try SecurityPolicy.validatePlainRead(entry: allowed))
        XCTAssertNoThrow(try SecurityPolicy.validatePlainRead(indexEntry: allowed.toIndexEntry()))
    }

    func testBrokerSetAndGetTestKeyRoundtrip() throws {
        // Use a short /tmp path to stay under macOS sockaddr_un.sun_path's 104-byte limit.
        let dir = URL(fileURLWithPath: "/tmp/kb-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let sockURL = dir.appendingPathComponent("broker.sock")

        final class InMemoryVault: @unchecked Sendable {
            private let lock = NSLock()
            var entries: [String: SecretEntry] = [:]

            func handle(_ req: BrokerRequest) -> BrokerResponse {
                lock.lock()
                defer { lock.unlock() }
                if req.action == "set", let payload = req.setRequest, let val = payload.value {
                    entries[payload.key] = SecretEntry(
                        key: payload.key,
                        value: val,
                        category: payload.category ?? "",
                        tags: payload.tags ?? [],
                        agentEnabled: payload.agentEnabled ?? false,
                        allowPlainRead: payload.allowPlainRead ?? false
                    )
                    return BrokerResponse(ok: true, stdout: "ok")
                }
                if req.action == "get", let key = req.keys.first {
                    guard let entry = entries[key] else {
                        return .failure("not found")
                    }
                    do {
                        try SecurityPolicy.validatePlainRead(entry: entry)
                        return BrokerResponse(ok: true, value: entry.value)
                    } catch {
                        return .failure(error.localizedDescription)
                    }
                }
                return .failure("unsupported")
            }
        }

        let vault = InMemoryVault()
        let server = BrokerServer(socketURL: sockURL) { req in
            vault.handle(req)
        }
        try server.start()
        defer { server.stop() }

        // 1. Write test_key = test_values with allowPlainRead enabled
        let setRes = BrokerClient.send(
            request: BrokerRequest(
                action: "set",
                keys: ["test_key"],
                setRequest: BrokerSetPayload(
                    key: "test_key",
                    value: "test_values",
                    category: "测试",
                    tags: ["demo"],
                    agentEnabled: true,
                    allowPlainRead: true
                )
            ),
            socketURL: sockURL
        )
        XCTAssertEqual(setRes?.ok, true)

        // 2. Read back test_key
        let getRes = BrokerClient.send(
            request: BrokerRequest(action: "get", keys: ["test_key"]),
            socketURL: sockURL
        )
        XCTAssertEqual(getRes?.ok, true)
        XCTAssertEqual(getRes?.value, "test_values")

        // 3. Write secret_only without allowPlainRead -> get must fail
        _ = BrokerClient.send(
            request: BrokerRequest(
                action: "set",
                keys: ["secret_only"],
                setRequest: BrokerSetPayload(
                    key: "secret_only",
                    value: "super_secret",
                    agentEnabled: true,
                    allowPlainRead: false
                )
            ),
            socketURL: sockURL
        )
        let deniedRes = BrokerClient.send(
            request: BrokerRequest(action: "get", keys: ["secret_only"]),
            socketURL: sockURL
        )
        XCTAssertEqual(deniedRes?.ok, false)
        XCTAssertNil(deniedRes?.value)
    }

    func testEnvNameAndLegacyDecode() throws {
        // Legacy JSON without `envName` defaults to "" and resolvedEnvName falls back to `key`
        let legacyJSON = """
        {
          "id": "22222222-2222-2222-2222-222222222222",
          "key": "openai_dev",
          "value": "sk-1234",
          "category": "AI",
          "tags": [],
          "note": "",
          "agentEnabled": true,
          "allowedDomains": [],
          "requireApproval": false,
          "createdAt": "2026-01-01T00:00:00Z",
          "updatedAt": "2026-01-01T00:00:00Z"
        }
        """
        let decoded = try KeyBoxJSON.makeDecoder().decode(SecretEntry.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.envName, "")
        XCTAssertEqual(decoded.resolvedEnvName, "openai_dev")

        let mapped = SecretEntry(key: "openai_dev", value: "sk-1234", envName: "OPENAI_API_KEY")
        XCTAssertEqual(mapped.resolvedEnvName, "OPENAI_API_KEY")
        XCTAssertEqual(mapped.toIndexEntry().resolvedEnvName, "OPENAI_API_KEY")

        XCTAssertNoThrow(try KeyValidator.validateEnvName("OPENAI_API_KEY"))
        XCTAssertNoThrow(try KeyValidator.validateEnvName("_PRIVATE_1"))
        XCTAssertNoThrow(try KeyValidator.validateEnvName("", allowEmpty: true))
        XCTAssertThrowsError(try KeyValidator.validateEnvName("", allowEmpty: false))
        XCTAssertThrowsError(try KeyValidator.validateEnvName("1BAD_NAME"))
        XCTAssertThrowsError(try KeyValidator.validateEnvName("BAD-NAME"))
    }

    func testDotEnvEngineRenderMergeAndTemplate() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertEqual(DotEnvEngine.formatValue("simple_val-123"), "simple_val-123")
        XCTAssertEqual(DotEnvEngine.formatValue("hello world$1"), "\"hello world\\$1\"")

        let secrets = [
            "openai_dev": "sk-secret-111",
            "db_dev": "postgres://u:p@localhost/db?a=1 b=2"
        ]

        // Fresh render with custom mapping
        let initial = try DotEnvEngine.renderEntries(
            mappings: [
                DotEnvMapping(envName: "OPENAI_API_KEY", keyName: "openai_dev"),
                DotEnvMapping(envName: "DATABASE_URL", keyName: "db_dev")
            ],
            secrets: secrets
        )
        XCTAssertTrue(initial.contains("OPENAI_API_KEY=sk-secret-111\n"))
        XCTAssertTrue(initial.contains("DATABASE_URL=\"postgres://u:p@localhost/db?a=1 b=2\"\n"))

        // Merge preserves comments & unrelated keys while updating existing var and appending new var
        let existing = """
        # App config
        NODE_ENV=development
        OPENAI_API_KEY=old_value
        """
        let merged = try DotEnvEngine.renderEntries(
            mappings: [
                DotEnvMapping(envName: "OPENAI_API_KEY", keyName: "openai_dev"),
                DotEnvMapping(envName: "NEW_DB_URL", keyName: "db_dev")
            ],
            secrets: secrets,
            existingContent: existing,
            merge: true
        )
        XCTAssertTrue(merged.contains("# App config"))
        XCTAssertTrue(merged.contains("NODE_ENV=development"))
        XCTAssertTrue(merged.contains("OPENAI_API_KEY=sk-secret-111"))
        XCTAssertFalse(merged.contains("old_value"))
        XCTAssertTrue(merged.contains("NEW_DB_URL=\"postgres://u:p@localhost/db?a=1 b=2\""))

        // Template extract + render + parse
        let tpl = "API_KEY={{openai_dev}}\nPLAIN=hello\n# comment\nexport DB=\"{{db_dev}}\"\n"
        XCTAssertEqual(DotEnvEngine.extractTemplateKeys(from: tpl), ["db_dev", "openai_dev"])
        let renderedTpl = try DotEnvEngine.renderTemplate(tpl, secrets: secrets)
        let parsed = DotEnvEngine.parseEnvFile(renderedTpl)
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed[0].name, "API_KEY")
        XCTAssertEqual(parsed[0].value, "sk-secret-111")
        XCTAssertEqual(parsed[1].name, "PLAIN")
        XCTAssertEqual(parsed[1].value, "hello")
        XCTAssertEqual(parsed[2].name, "DB")
        XCTAssertEqual(parsed[2].value, "postgres://u:p@localhost/db?a=1 b=2")

        // File write permissions must be 0600
        let envURL = dir.appendingPathComponent(".env")
        try DotEnvEngine.writeDotEnvFile(content: merged, to: envURL)
        let attrs = try FileManager.default.attributesOfItem(atPath: envURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o600)
    }

    func testBrokerDotEnvRoundtrip() throws {
        let dir = URL(fileURLWithPath: "/tmp/kb-de-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sockURL = dir.appendingPathComponent("broker.sock")
        let envURL = dir.appendingPathComponent(".env")
        let secretVal = "sk-never-return-over-broker-999"

        let server = BrokerServer(socketURL: sockURL) { req in
            if req.action == "dotenv", let p = req.dotEnvRequest {
                do {
                    let content = try DotEnvEngine.renderEntries(
                        mappings: p.mappings,
                        secrets: ["api_key": secretVal],
                        merge: p.merge
                    )
                    try DotEnvEngine.writeDotEnvFile(content: content, to: URL(fileURLWithPath: p.outputPath))
                    return BrokerResponse(ok: true, stdout: "written:\(p.mappings.map(\.envName).joined(separator: ","))\n")
                } catch {
                    return .failure(error.localizedDescription)
                }
            }
            return .failure("unsupported")
        }
        try server.start()
        defer { server.stop() }

        let res = BrokerClient.send(
            request: BrokerRequest(
                action: "dotenv",
                keys: ["api_key"],
                dotEnvRequest: BrokerDotEnvPayload(
                    outputPath: envURL.path,
                    mappings: [DotEnvMapping(envName: "MAPPED_API_KEY", keyName: "api_key")],
                    merge: false
                )
            ),
            socketURL: sockURL
        )
        XCTAssertEqual(res?.ok, true)
        XCTAssertFalse((res?.stdout ?? "").contains(secretVal))
        let content = try String(contentsOf: envURL, encoding: .utf8)
        XCTAssertTrue(content.contains("MAPPED_API_KEY=\(secretVal)"))
        let attrs = try FileManager.default.attributesOfItem(atPath: envURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o600)
    }

    func testVaultPayloadLockOnSleepLegacyDecode() throws {
        let legacyJSON = """
        {
          "version": 1,
          "entries": [],
          "touchIDEnabled": true,
          "autoLockMinutes": 15
        }
        """
        let decoded = try KeyBoxJSON.makeDecoder().decode(VaultPayload.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.autoLockMinutes, 15)
        XCTAssertTrue(decoded.touchIDEnabled)
        XCTAssertTrue(decoded.lockOnSleepOrScreenLock)
    }

    func testDotEnvParseLinesAndMakeKeyName() {
        let content = """
        # App header
        export OPENAI_API_KEY="sk-abc"
        DB_URL='postgres://u:p@h/db'

        SIMPLE=123
        """
        let lines = DotEnvEngine.parseEnvLines(content)
        XCTAssertEqual(lines.count, 5)
        XCTAssertNil(lines[0].envName)
        XCTAssertEqual(lines[0].rawLine, "# App header")
        XCTAssertEqual(lines[1].envName, "OPENAI_API_KEY")
        XCTAssertEqual(lines[1].value, "sk-abc")
        XCTAssertEqual(lines[2].envName, "DB_URL")
        XCTAssertEqual(lines[2].value, "postgres://u:p@h/db")
        XCTAssertNil(lines[3].envName)
        XCTAssertEqual(lines[4].envName, "SIMPLE")
        XCTAssertEqual(lines[4].value, "123")

        XCTAssertEqual(DotEnvEngine.makeKeyName(prefix: "myapp_", envName: "OPENAI_API_KEY"), "myapp_openai_api_key")
    }

    func testBrokerImportEnvRoundtrip() throws {
        let dir = URL(fileURLWithPath: "/tmp/kb-imp-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sockURL = dir.appendingPathComponent("broker.sock")
        final class StoreBox: @unchecked Sendable {
            var entries: [String: SecretEntry] = [
                "protected_key": SecretEntry(key: "protected_key", value: "keep_me", agentEnabled: false)
            ]
        }
        let box = StoreBox()

        let server = BrokerServer(socketURL: sockURL) { req in
            if req.action == "import-env", let p = req.importEnvRequest {
                var created = 0
                var skipped: [String] = []
                for item in p.items {
                    if let existing = box.entries[item.key], !existing.agentEnabled {
                        skipped.append(item.key)
                        continue
                    }
                    box.entries[item.key] = SecretEntry(
                        key: item.key,
                        value: item.value,
                        envName: item.envName,
                        category: p.category,
                        tags: p.tags,
                        agentEnabled: p.agentEnabled
                    )
                    created += 1
                }
                return BrokerResponse(ok: true, stdout: "created:\(created),skipped:\(skipped.count)\n")
            }
            return .failure("unsupported")
        }
        try server.start()
        defer { server.stop() }

        let res = BrokerClient.send(
            request: BrokerRequest(
                action: "import-env",
                keys: ["protected_key", "app_a", "app_b"],
                importEnvRequest: BrokerImportEnvPayload(
                    items: [
                        BrokerImportEnvItem(key: "protected_key", envName: "PROT", value: "hack"),
                        BrokerImportEnvItem(key: "app_a", envName: "APP_A", value: "val_a_secret"),
                        BrokerImportEnvItem(key: "app_b", envName: "APP_B", value: "val_b_secret")
                    ],
                    category: "my-app",
                    tags: ["dev"],
                    agentEnabled: true
                )
            ),
            socketURL: sockURL
        )
        XCTAssertEqual(res?.ok, true)
        XCTAssertEqual(res?.stdout, "created:2,skipped:1\n")
        XCTAssertFalse((res?.stdout ?? "").contains("val_a_secret"))
        XCTAssertEqual(box.entries["protected_key"]?.value, "keep_me")
        XCTAssertEqual(box.entries["app_a"]?.envName, "APP_A")
        XCTAssertEqual(box.entries["app_b"]?.category, "my-app")
    }

    func testAgentIntegrationInstallDetectUpdateUninstall() throws {
        let fakeHome = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: fakeHome) }

        // Simulate Codex directory existing
        let codexDir = fakeHome.appendingPathComponent(".codex", isDirectory: true)
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)

        let targets = AgentIntegrationManager.defaultTargets(homeDirectory: fakeHome)
        let codex = try XCTUnwrap(targets.first(where: { $0.id == "codex" }))
        let cursor = try XCTUnwrap(targets.first(where: { $0.id == "cursor" }))

        XCTAssertTrue(AgentIntegrationManager.isDetected(codex))
        XCTAssertFalse(AgentIntegrationManager.isDetected(cursor))

        let v1 = Data("# KeyBox Skill v1\n".utf8)
        let v2 = Data("# KeyBox Skill v2\n".utf8)

        XCTAssertEqual(AgentIntegrationManager.status(for: codex, bundledSkillData: v1), .notInstalled)

        try AgentIntegrationManager.installSkill(bundledSkillData: v1, to: codex)
        XCTAssertEqual(AgentIntegrationManager.status(for: codex, bundledSkillData: v1), .upToDate)
        XCTAssertEqual(AgentIntegrationManager.status(for: codex, bundledSkillData: v2), .outdated)

        try AgentIntegrationManager.installSkill(bundledSkillData: v2, to: codex)
        XCTAssertEqual(AgentIntegrationManager.status(for: codex, bundledSkillData: v2), .upToDate)

        // Custom directory install appends keybox/SKILL.md when not already named keybox
        let customParent = fakeHome.appendingPathComponent("custom-skills", isDirectory: true)
        let writtenURL = try AgentIntegrationManager.installSkill(bundledSkillData: v2, toCustomDirectory: customParent)
        XCTAssertEqual(writtenURL.path, customParent.appendingPathComponent("keybox/SKILL.md").path)
        XCTAssertEqual(try Data(contentsOf: writtenURL), v2)

        try AgentIntegrationManager.uninstallSkill(from: codex)
        XCTAssertEqual(AgentIntegrationManager.status(for: codex, bundledSkillData: v2), .notInstalled)

        // CLI symlink install and status check
        let fakeExec = fakeHome.appendingPathComponent("KeyBox.app/Contents/MacOS/KeyBox")
        XCTAssertEqual(AgentIntegrationManager.cliStatus(executablePath: fakeExec.path, homeDirectory: fakeHome), .notInstalled)
        _ = try AgentIntegrationManager.installCLILink(executablePath: fakeExec.path, homeDirectory: fakeHome)
        XCTAssertEqual(AgentIntegrationManager.cliStatus(executablePath: fakeExec.path, homeDirectory: fakeHome), .installed)
    }
}
