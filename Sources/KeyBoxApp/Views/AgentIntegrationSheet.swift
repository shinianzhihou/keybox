import AppKit
import KeyBoxCore
import SwiftUI

struct AgentIntegrationSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var bundledData: Data?
    @State private var targets: [AgentTarget] = AgentIntegrationManager.defaultTargets()
    @State private var refreshToken = UUID()
    @State private var bannerMessage: String?
    @State private var errorMessage: String?
    @State private var showPreview = false

    private var execPath: String {
        AgentIntegrationManager.currentExecutablePath()
    }

    private var cliStatus: CLIInstallStatus {
        _ = refreshToken
        return AgentIntegrationManager.cliStatus(executablePath: execPath)
    }

    private var isPathConfigured: Bool {
        AgentIntegrationManager.isLocalBinInPATH()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("安装 Agent Skill 与 CLI")
                        .font(.title3.bold())
                    Text("KeyBox.app 已内置完整中文 SKILL.md，可直接把 App 发给他人，打开即可一键配置本机 Agent。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("完成") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            if bundledData == nil {
                Text("未在当前运行包中找到内置 SKILL.md。请使用 scripts/build_and_install.sh 重新打包 KeyBox.app。")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            } else {
                // One-click setup card
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("新设备一键就绪")
                            .font(.body.weight(.semibold))
                        Text("自动创建 ~/.local/bin/keybox 命令行软链，并将中文 Skill 写入全部已检测到的 Agent 目录。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("一键安装全部") {
                        installAllDetected()
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
                }
                .padding(12)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }

            if let bannerMessage {
                Label(bannerMessage, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            // CLI link card
            GroupBox("命令行工具 (keybox CLI)") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("~/.local/bin/keybox")
                                .font(.system(.body, design: .monospaced).weight(.medium))
                            cliStatusBadge
                        }
                        Spacer()
                        Button(cliStatus == .installed ? "重新链接" : "安装 / 修复 CLI") {
                            installCLI()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if !isPathConfigured {
                        HStack(spacing: 8) {
                            Text("检测到 ~/.local/bin 尚未加入 PATH，新终端可能找不到 `keybox` 命令。")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("复制 PATH 命令") {
                                copyToClipboard("echo 'export PATH=\"$HOME/.local/bin:$PATH\"' >> ~/.zshrc && source ~/.zshrc")
                                bannerMessage = "已复制 PATH 配置命令，在终端执行一次即可。"
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
                .padding(4)
            }

            // Agent targets list
            GroupBox("Agent Skill 目录（点击一键写入）") {
                List(targets) { target in
                    agentRow(target)
                }
                .listStyle(.inset)
                .frame(minHeight: 220)
            }

            HStack(spacing: 10) {
                Button {
                    installToCustomFolder()
                } label: {
                    Label("写入自定义目录...", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.bordered)
                .disabled(bundledData == nil)

                Button {
                    if let data = bundledData, let text = String(data: data, encoding: .utf8) {
                        copyToClipboard(text)
                        bannerMessage = "已复制内置中文 SKILL.md 全文。"
                    }
                } label: {
                    Label("复制 Skill 内容", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .disabled(bundledData == nil)

                Button {
                    showPreview = true
                } label: {
                    Label("预览", systemImage: "eye")
                }
                .buttonStyle(.bordered)
                .disabled(bundledData == nil)

                Spacer()
            }
        }
        .padding(18)
        .frame(minWidth: 660, minHeight: 560)
        .onAppear {
            bundledData = AgentIntegrationManager.loadBundledSkillData()
        }
        .sheet(isPresented: $showPreview) {
            skillPreviewSheet
        }
    }

    @ViewBuilder
    private var cliStatusBadge: some View {
        switch cliStatus {
        case .installed:
            Text("已就绪 · 指向当前 KeyBox.app")
                .font(.caption2)
                .foregroundStyle(.green)
        case .pointsElsewhere(let other):
            Text("指向其他路径：\(other)")
                .font(.caption2)
                .foregroundStyle(.orange)
                .lineLimit(1)
                .truncationMode(.middle)
        case .notInstalled:
            Text("未安装")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func agentRow(_ target: AgentTarget) -> some View {
        let _ = refreshToken
        let detected = AgentIntegrationManager.isDetected(target)
        let status = bundledData.map { AgentIntegrationManager.status(for: target, bundledSkillData: $0) } ?? .notInstalled

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(target.name)
                        .font(.body.weight(.medium))
                    if detected {
                        Text("已检测")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.14), in: Capsule())
                            .foregroundStyle(.green)
                    }
                }
                Text(target.subtitle)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            switch status {
            case .upToDate:
                Text("最新")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.green.opacity(0.14), in: Capsule())
                    .foregroundStyle(.green)
            case .outdated:
                Text("有更新")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.16), in: Capsule())
                    .foregroundStyle(.orange)
            case .notInstalled:
                Text("未安装")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Button(status == .outdated ? "更新" : (status == .upToDate ? "重写" : "安装")) {
                install(to: target)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(bundledData == nil)

            if status != .notInstalled {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([target.skillFileURL])
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("在访达中显示")

                Button(role: .destructive) {
                    remove(from: target)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("移除此目录的 Skill")
            }
        }
        .padding(.vertical, 3)
    }

    private var skillPreviewSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("内置中文 SKILL.md 预览")
                    .font(.headline)
                Spacer()
                Button("关闭") { showPreview = false }
                    .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                Text(bundledData.flatMap { String(data: $0, encoding: .utf8) } ?? "")
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(16)
        .frame(minWidth: 640, minHeight: 460)
    }

    private func installCLI() {
        errorMessage = nil
        do {
            let link = try AgentIntegrationManager.installCLILink(executablePath: execPath)
            bannerMessage = "已链接 CLI：\(link.path)"
            refreshToken = UUID()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func install(to target: AgentTarget) {
        errorMessage = nil
        guard let bundledData else { return }
        do {
            try AgentIntegrationManager.installSkill(bundledSkillData: bundledData, to: target)
            bannerMessage = "已写入 \(target.name)：\(target.subtitle)"
            refreshToken = UUID()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func remove(from target: AgentTarget) {
        errorMessage = nil
        do {
            try AgentIntegrationManager.uninstallSkill(from: target)
            bannerMessage = "已移除 \(target.name) 的 Skill。"
            refreshToken = UUID()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func installAllDetected() {
        errorMessage = nil
        guard let bundledData else { return }
        do {
            _ = try AgentIntegrationManager.installCLILink(executablePath: execPath)
            var chosen = targets.filter { AgentIntegrationManager.isDetected($0) }
            if chosen.isEmpty {
                chosen = targets.filter { $0.id == "antigravity" || $0.id == "agents" }
            }
            for target in chosen {
                try AgentIntegrationManager.installSkill(bundledSkillData: bundledData, to: target)
            }
            bannerMessage = "一键安装完成：CLI + \(chosen.map(\.name).joined(separator: "、"))"
            refreshToken = UUID()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func installToCustomFolder() {
        errorMessage = nil
        guard let bundledData else { return }
        let panel = NSOpenPanel()
        panel.title = "选择要写入 Skill 的目录（自动生成 keybox/SKILL.md）"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let dirURL = panel.url else { return }
        do {
            let dest = try AgentIntegrationManager.installSkill(bundledSkillData: bundledData, toCustomDirectory: dirURL)
            bannerMessage = "已写入：\(dest.path)"
            refreshToken = UUID()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}
