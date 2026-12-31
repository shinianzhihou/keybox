import SwiftUI

struct LockView: View {
    @ObservedObject var viewModel: VaultViewModel
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var enableTouchID = true

    var body: some View {
        VStack(spacing: 20) {
            Spacer()

            VStack(spacing: 10) {
                if let icon = AppIconLoader.loadImage() {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 84, height: 84)
                } else {
                    Image(systemName: viewModel.vaultExists ? "lock.shield.fill" : "key.fill")
                        .font(.system(size: 50))
                        .foregroundStyle(Color.accentColor)
                }

                Text(viewModel.vaultExists ? "解锁 KeyBox" : "创建本地离线密钥库")
                    .font(.title.bold())

                Text("100% 本地离线 · AES-256-GCM 加密 · 零网络遥测")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                if viewModel.vaultExists {
                    SecureField("请输入主密码", text: $password)
                        .textFieldStyle(.roundedBorder)
                        .disabled(viewModel.isBusy)
                        .onSubmit {
                            guard !password.isEmpty, !viewModel.isBusy else { return }
                            viewModel.unlockWithPassword(password)
                            password = ""
                        }

                    HStack(spacing: 10) {
                        Button {
                            viewModel.unlockWithPassword(password)
                            password = ""
                        } label: {
                            HStack(spacing: 6) {
                                if viewModel.isBusy {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Label("主密码解锁", systemImage: "lock.open")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(password.isEmpty || viewModel.isBusy)

                        if viewModel.hasStoredTouchIDKey && viewModel.canUseTouchID {
                            Button {
                                viewModel.unlockWithTouchID()
                            } label: {
                                Label("Touch ID", systemImage: "touchid")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .disabled(viewModel.isBusy)
                        }
                    }
                } else {
                    Text("设置一个强主密码。此密码仅用于本地派生 AES-256-GCM 密钥，请妥善记住（无法找回）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    SecureField("设置主密码", text: $password)
                        .textFieldStyle(.roundedBorder)

                    SecureField("确认主密码", text: $confirmPassword)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            create()
                        }

                    if viewModel.canUseTouchID {
                        Toggle("启用 Touch ID 辅助解锁（仅限本机，不同步 iCloud）", isOn: $enableTouchID)
                            .font(.callout)
                    }

                    Button {
                        create()
                    } label: {
                        HStack(spacing: 6) {
                            if viewModel.isBusy {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Label("创建密钥库", systemImage: "checkmark.shield")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(password.isEmpty || confirmPassword.isEmpty || viewModel.isBusy)
                }

                if let error = viewModel.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 380)
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Text("存储位置：\(viewModel.store.vaultURL.path)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .textSelection(.enabled)

            Button {
                viewModel.showAgentIntegrationSheet = true
            } label: {
                Label("安装 Agent Skill 与 CLI", systemImage: "sparkles")
            }
            .buttonStyle(.borderless)
            .font(.caption)

            Spacer()
        }
        .padding(32)
        .onAppear {
            if viewModel.vaultExists && viewModel.hasStoredTouchIDKey && viewModel.canUseTouchID {
                // Keep manual button so first launch stays predictable and user-controlled.
            } else {
                enableTouchID = viewModel.canUseTouchID
            }
        }
    }

    private func create() {
        viewModel.createVault(
            password: password,
            confirmPassword: confirmPassword,
            enableTouchID: viewModel.canUseTouchID && enableTouchID
        )
        password = ""
        confirmPassword = ""
    }
}
