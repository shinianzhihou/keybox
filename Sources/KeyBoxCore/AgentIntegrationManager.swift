import Foundation

public struct AgentTarget: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let detectDir: URL
    public let skillFileURL: URL

    public init(id: String, name: String, subtitle: String, detectDir: URL, skillFileURL: URL) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.detectDir = detectDir
        self.skillFileURL = skillFileURL
    }
}

public enum SkillInstallStatus: Equatable, Sendable {
    case upToDate
    case outdated
    case notInstalled
}

public enum CLIInstallStatus: Equatable, Sendable {
    case installed
    case pointsElsewhere(String)
    case notInstalled
}

public enum AgentIntegrationManager {
    public static func defaultTargets(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [AgentTarget] {
        [
            AgentTarget(
                id: "antigravity",
                name: "Antigravity (Gemini)",
                subtitle: "~/.gemini/config/skills/keybox/SKILL.md",
                detectDir: homeDirectory.appendingPathComponent(".gemini", isDirectory: true),
                skillFileURL: homeDirectory.appendingPathComponent(".gemini/config/skills/keybox/SKILL.md")
            ),
            AgentTarget(
                id: "claude",
                name: "Claude Code",
                subtitle: "~/.claude/skills/keybox/SKILL.md",
                detectDir: homeDirectory.appendingPathComponent(".claude", isDirectory: true),
                skillFileURL: homeDirectory.appendingPathComponent(".claude/skills/keybox/SKILL.md")
            ),
            AgentTarget(
                id: "codex",
                name: "Codex",
                subtitle: "~/.codex/skills/keybox/SKILL.md",
                detectDir: homeDirectory.appendingPathComponent(".codex", isDirectory: true),
                skillFileURL: homeDirectory.appendingPathComponent(".codex/skills/keybox/SKILL.md")
            ),
            AgentTarget(
                id: "agents",
                name: "通用 Agents (.agents)",
                subtitle: "~/.agents/skills/keybox/SKILL.md",
                detectDir: homeDirectory.appendingPathComponent(".agents", isDirectory: true),
                skillFileURL: homeDirectory.appendingPathComponent(".agents/skills/keybox/SKILL.md")
            ),
            AgentTarget(
                id: "cursor",
                name: "Cursor",
                subtitle: "~/.cursor/skills/keybox/SKILL.md",
                detectDir: homeDirectory.appendingPathComponent(".cursor", isDirectory: true),
                skillFileURL: homeDirectory.appendingPathComponent(".cursor/skills/keybox/SKILL.md")
            )
        ]
    }

    public static func isDetected(_ target: AgentTarget) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: target.detectDir.path, isDirectory: &isDir) && isDir.boolValue
    }

    public static func status(for target: AgentTarget, bundledSkillData: Data) -> SkillInstallStatus {
        guard FileManager.default.fileExists(atPath: target.skillFileURL.path) else {
            return .notInstalled
        }
        guard let existing = try? Data(contentsOf: target.skillFileURL) else {
            return .outdated
        }
        return existing == bundledSkillData ? .upToDate : .outdated
    }

    public static func installSkill(bundledSkillData: Data, to target: AgentTarget) throws {
        try writeSkillFile(data: bundledSkillData, to: target.skillFileURL)
    }

    public static func installSkill(bundledSkillData: Data, toCustomDirectory dirURL: URL) throws -> URL {
        let destFile: URL
        if dirURL.lastPathComponent.lowercased() == "keybox" {
            destFile = dirURL.appendingPathComponent("SKILL.md")
        } else {
            destFile = dirURL.appendingPathComponent("keybox", isDirectory: true).appendingPathComponent("SKILL.md")
        }
        try writeSkillFile(data: bundledSkillData, to: destFile)
        return destFile
    }

    private static func writeSkillFile(data: Data, to fileURL: URL) throws {
        let fm = FileManager.default
        let parent = fileURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: [.atomic])
            try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fileURL.path)
        } catch {
            throw KeyBoxError.ioError("写入 Skill 失败（\(fileURL.path)）：\(error.localizedDescription)")
        }
    }

    public static func uninstallSkill(from target: AgentTarget) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: target.skillFileURL.path) else { return }
        do {
            try fm.removeItem(at: target.skillFileURL)
            let parent = target.skillFileURL.deletingLastPathComponent()
            if parent.lastPathComponent == "keybox",
               let contents = try? fm.contentsOfDirectory(atPath: parent.path),
               contents.isEmpty {
                try? fm.removeItem(at: parent)
            }
        } catch {
            throw KeyBoxError.ioError("移除 Skill 失败（\(target.skillFileURL.path)）：\(error.localizedDescription)")
        }
    }

    public static func cliLinkURL(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory.appendingPathComponent(".local/bin/keybox")
    }

    public static func currentExecutablePath() -> String {
        if let execPath = Bundle.main.executablePath, !execPath.isEmpty {
            return URL(fileURLWithPath: execPath).resolvingSymlinksInPath().standardizedFileURL.path
        }
        let arg0 = CommandLine.arguments[0]
        return URL(fileURLWithPath: arg0).resolvingSymlinksInPath().standardizedFileURL.path
    }

    public static func cliStatus(
        executablePath: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> CLIInstallStatus {
        let linkURL = cliLinkURL(homeDirectory: homeDirectory)
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: linkURL.path) else {
            return .notInstalled
        }
        let fileType = attrs[.type] as? FileAttributeType
        if fileType == .typeSymbolicLink,
           let dest = try? fm.destinationOfSymbolicLink(atPath: linkURL.path) {
            let resolvedDest = URL(fileURLWithPath: dest, relativeTo: linkURL.deletingLastPathComponent()).standardizedFileURL.path
            let expected = URL(fileURLWithPath: executablePath).standardizedFileURL.path
            return resolvedDest == expected ? .installed : .pointsElsewhere(resolvedDest)
        }
        return .pointsElsewhere(linkURL.path)
    }

    public static func installCLILink(
        executablePath: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> URL {
        let fm = FileManager.default
        let linkURL = cliLinkURL(homeDirectory: homeDirectory)
        let binDir = linkURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
            if (try? fm.attributesOfItem(atPath: linkURL.path)) != nil {
                try fm.removeItem(at: linkURL)
            }
            try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: executablePath)
            return linkURL
        } catch {
            throw KeyBoxError.ioError("创建 CLI 软链接失败（\(linkURL.path)）：\(error.localizedDescription)")
        }
    }

    public static func isLocalBinInPATH(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        let localBin = homeDirectory.appendingPathComponent(".local/bin").standardizedFileURL.path
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
        if pathEnv.split(separator: ":").contains(where: { URL(fileURLWithPath: String($0)).standardizedFileURL.path == localBin }) {
            return true
        }
        let zshrc = homeDirectory.appendingPathComponent(".zshrc")
        if let content = try? String(contentsOf: zshrc, encoding: .utf8), content.contains(".local/bin") {
            return true
        }
        return false
    }

    public static func loadBundledSkillData() -> Data? {
        if let url = Bundle.main.url(forResource: "SKILL", withExtension: "md"),
           let data = try? Data(contentsOf: url) {
            return data
        }
        // Fallback when invoked through CLI symlink inside KeyBox.app/Contents/MacOS/KeyBox
        let execURL = URL(fileURLWithPath: currentExecutablePath()).resolvingSymlinksInPath()
        let resourceURL = execURL
            .deletingLastPathComponent() // MacOS
            .deletingLastPathComponent() // Contents
            .appendingPathComponent("Resources/SKILL.md")
        if let data = try? Data(contentsOf: resourceURL) {
            return data
        }
        // Dev fallback (`swift run`)
        let cwdSkill = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("skill/SKILL.md")
        if let data = try? Data(contentsOf: cwdSkill) {
            return data
        }
        return nil
    }
}
