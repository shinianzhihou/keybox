import AppKit
import SwiftUI

struct SettingsAuditView: View {
    @ObservedObject var viewModel: VaultViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var feedback: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("设置与审计")
                    .font(.title3.bold())
                Spacer()
                Button("完成") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            TabView {
                settingsTab
                    .tabItem {
                        Label("安全设置", systemImage: "shield.lefthalf.filled")
                    }

                auditTab
                    .tabItem {
                        Label("审计日志", systemImage: "list.bullet.rectangle")
                    }
            }
            .padding(12)
        }
    }

    private var settingsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("解锁与备份") {
                    VStack(alignment: .leading, spacing: 12) {
                        if viewModel.canUseTouchID {
                            Toggle(
                                "启用 Touch ID 辅助解锁（仅限本机，不同步 iCloud）",
                                isOn: Binding(
                                    get: { viewModel.touchIDEnabled },
                                    set: { viewModel.setTouchIDEnabled($0) }
                                )
                            )
                        } else {
                            Text("当前设备不支持 Touch ID 生物识别。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Divider()

                        Picker(
                            "无操作自动锁定",
                            selection: Binding(
                                get: { viewModel.autoLockMinutes },
                                set: { viewModel.setAutoLockMinutes($0) }
                            )
                        ) {
                            Text("15 分钟").tag(15)
                            Text("1 小时").tag(60)
                            Text("4 小时").tag(240)
                            Text("8 小时").tag(480)
                            Text("从不自动锁定").tag(0)
                        }

                        Toggle(
                            "电脑休眠或锁屏时自动锁定",
                            isOn: Binding(
                                get: { viewModel.lockOnSleepOrScreenLock },
                                set: { viewModel.setLockOnSleepOrScreenLock($0) }
                            )
                        )
                        .font(.callout)

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("离线加密备份与恢复")
                                    .font(.body.weight(.medium))
                                Text("原样复制或恢复 AES-256-GCM 密文文件 `vault.enc`（恢复前自动备份现有库）。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("从备份恢复") {
                                if viewModel.restoreEncryptedBackup() {
                                    dismiss()
                                }
                            }
                            .buttonStyle(.bordered)
                            Button("导出 vault.enc") {
                                viewModel.exportEncryptedBackup()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(6)
                }

                GroupBox("修改主密码") {
                    VStack(alignment: .leading, spacing: 10) {
                        SecureField("当前主密码", text: $currentPassword)
                            .textFieldStyle(.roundedBorder)
                        SecureField("新主密码", text: $newPassword)
                            .textFieldStyle(.roundedBorder)
                        SecureField("确认新主密码", text: $confirmPassword)
                            .textFieldStyle(.roundedBorder)

                        HStack {
                            if let feedback {
                                Text(feedback)
                                    .font(.caption)
                                    .foregroundStyle(feedback.contains("已更新") ? .green : .red)
                            }
                            Spacer()
                            Button("更新主密码") {
                                if viewModel.changeMasterPassword(
                                    currentPassword: currentPassword,
                                    newPassword: newPassword,
                                    confirmPassword: confirmPassword
                                ) {
                                    currentPassword = ""
                                    newPassword = ""
                                    confirmPassword = ""
                                    feedback = "主密码已更新"
                                } else {
                                    feedback = viewModel.errorMessage ?? "修改失败"
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(currentPassword.isEmpty || newPassword.isEmpty || confirmPassword.isEmpty)
                        }
                    }
                    .padding(6)
                }

                GroupBox("本地路径") {
                    VStack(alignment: .leading, spacing: 8) {
                        pathRow(label: "密钥库目录", path: viewModel.store.baseDirectory.path)
                        pathRow(label: "密文文件", path: viewModel.store.vaultURL.path)
                        pathRow(label: "元数据索引", path: viewModel.store.indexURL.path)
                        pathRow(label: "审计日志", path: viewModel.store.auditURL.path)
                        pathRow(label: "Agent Skill", path: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/config/skills/keybox/SKILL.md").path)

                        HStack(spacing: 10) {
                            Button("在访达中打开 ~/.keybox") {
                                NSWorkspace.shared.open(viewModel.store.baseDirectory)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                    viewModel.showAgentIntegrationSheet = true
                                }
                            } label: {
                                Label("管理 / 一键安装 Agent Skill 与 CLI...", systemImage: "sparkles")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(6)
                }
            }
            .padding(8)
        }
    }

    private func pathRow(label: String, path: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .leading)
            Text(path)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
            Spacer()
        }
    }

    private var auditTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("仅记录时间、动作、Key 名称、目标与放行结果，绝不包含任何明文密钥。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    viewModel.refreshAudit()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if viewModel.auditEvents.isEmpty {
                VStack {
                    Spacer()
                    Text("暂无审计记录")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(viewModel.auditEvents) { event in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: event.allowed ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(event.allowed ? .green : .red)
                            .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(event.action.uppercased())
                                    .font(.caption.monospaced().bold())
                                if !event.keys.isEmpty {
                                    Text(event.keys.joined(separator: ", "))
                                        .font(.caption.monospaced())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.secondary.opacity(0.14), in: Capsule())
                                }
                                Spacer()
                                Text(event.timestamp.formatted(date: .abbreviated, time: .standard))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Text(event.target)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .lineLimit(2)

                            if let reason = event.reason, !reason.isEmpty {
                                Text(reason)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
            }
        }
        .padding(8)
    }
}
