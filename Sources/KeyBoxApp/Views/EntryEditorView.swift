import KeyBoxCore
import SwiftUI

struct EntryEditorView: View {
    @ObservedObject var viewModel: VaultViewModel
    let isNew: Bool
    private let originalEntry: SecretEntry

    @State private var draft: SecretEntry
    @State private var revealValue = false
    @State private var newTagInput = ""
    @State private var domainsText: String
    @State private var showDeleteConfirm = false
    @State private var localError: String?

    init(entry: SecretEntry, viewModel: VaultViewModel, isNew: Bool = false) {
        self.viewModel = viewModel
        self.isNew = isNew
        self.originalEntry = entry
        _draft = State(initialValue: entry)
        _domainsText = State(initialValue: entry.allowedDomains.joined(separator: "\n"))
    }

    private var parsedDomainsPreview: [String] {
        KeyValidator.normalizeDomains(
            domainsText
                .split(whereSeparator: { $0 == "\n" || $0 == "," || $0 == "，" || $0 == " " })
                .map { String($0) }
        )
    }

    private var hasUnsavedChanges: Bool {
        draft.key != originalEntry.key
            || draft.value != originalEntry.value
            || draft.envName != originalEntry.envName
            || draft.category != originalEntry.category
            || draft.tags != originalEntry.tags
            || draft.note != originalEntry.note
            || draft.agentEnabled != originalEntry.agentEnabled
            || draft.allowPlainRead != originalEntry.allowPlainRead
            || draft.requireApproval != originalEntry.requireApproval
            || parsedDomainsPreview != originalEntry.allowedDomains
            || !newTagInput.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Header
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(draft.key.isEmpty ? "新建密钥" : draft.key)
                                .font(.system(.title3, design: .monospaced).bold())
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if isNew || hasUnsavedChanges {
                                Text(isNew ? "草稿" : "未保存")
                                    .font(.caption2.weight(.semibold))
                                    .fixedSize()
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }
                        Text(isNew ? "填写名称与值后点击保存写入加密库" : "更新于 \(draft.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    if !isNew && !draft.key.isEmpty {
                        Menu {
                            Button("复制 keybox run 命令") {
                                copyText("keybox run --key \(draft.key) -- <你的命令>")
                            }
                            Button("复制 keybox dotenv 命令") {
                                copyText("keybox dotenv -o .env --key \(draft.key) --merge")
                            }
                            Button("复制 keybox fetch 命令") {
                                let domain = draft.allowedDomains.first ?? "api.example.com"
                                let host = domain.hasPrefix("*.") ? "api." + domain.dropFirst(2) : domain
                                copyText("keybox fetch \"https://\(host)/\" --key \(draft.key) --header \"Authorization: Bearer {{\(draft.key)}}\"")
                            }
                        } label: {
                            Label("CLI", systemImage: "terminal")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }

                    if isNew {
                        Button("取消") {
                            viewModel.cancelCreatingNewEntry()
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                    } else {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                    }

                    Button {
                        save()
                    } label: {
                        Label("保存", systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
                    .keyboardShortcut("s", modifiers: .command)
                }

                if let error = localError ?? viewModel.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                // Core KV Card
                GroupBox("基础信息（KV）") {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Key（唯一名称）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("例如 OPENAI_API_KEY", text: $draft.key)
                                .font(.system(.body, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("默认环境变量名（可选）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("例如 OPENAI_API_KEY（留空默认同 Key 名）", text: $draft.envName)
                                .font(.system(.body, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                            Text("代码与 `keybox run` / `keybox dotenv` 默认读取的环境变量名：\(draft.resolvedEnvName)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Value（加密存储于 vault.enc）")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    revealValue.toggle()
                                } label: {
                                    Label(revealValue ? "隐藏" : "显示", systemImage: revealValue ? "eye.slash" : "eye")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)

                                Button {
                                    viewModel.copySecretWithAutoClear(draft.value, seconds: 30)
                                } label: {
                                    Label("复制", systemImage: "doc.on.doc")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .disabled(draft.value.isEmpty)
                            }

                            if revealValue {
                                TextField("输入密钥值", text: $draft.value, axis: .vertical)
                                    .font(.system(.body, design: .monospaced))
                                    .lineLimit(1...5)
                                    .textFieldStyle(.roundedBorder)
                            } else {
                                SecureField("输入密钥值", text: $draft.value)
                                    .font(.system(.body, design: .monospaced))
                                    .textFieldStyle(.roundedBorder)
                            }
                        }

                        // Category
                        VStack(alignment: .leading, spacing: 6) {
                            Text("分类")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("例如 AI / GitHub / 云服务 / 数据库", text: $draft.category)
                                .textFieldStyle(.roundedBorder)

                            let existing = viewModel.allCategoryNames
                            if !existing.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(existing, id: \.self) { cat in
                                            Button(cat) {
                                                draft.category = cat
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                            .lineLimit(1)
                                            .fixedSize()
                                            .tint(draft.category == cat ? .accentColor : .secondary)
                                        }
                                    }
                                }
                            }
                        }

                        // Tags
                        VStack(alignment: .leading, spacing: 6) {
                            Text("标签")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)

                            if !draft.tags.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(draft.tags, id: \.self) { tag in
                                            HStack(spacing: 4) {
                                                Text("#\(tag)")
                                                    .font(.caption)
                                                    .lineLimit(1)
                                                Button {
                                                    draft.tags.removeAll { $0 == tag }
                                                } label: {
                                                    Image(systemName: "xmark.circle.fill")
                                                        .font(.caption2)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                            .fixedSize()
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.secondary.opacity(0.15), in: Capsule())
                                        }
                                    }
                                }
                            }

                            HStack {
                                TextField("输入标签后回车（支持逗号分隔）", text: $newTagInput)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit {
                                        addTagsFromInput()
                                    }
                                Button("添加") {
                                    addTagsFromInput()
                                }
                                .buttonStyle(.bordered)
                                .disabled(newTagInput.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        }

                        // Note
                        VStack(alignment: .leading, spacing: 4) {
                            Text("备注")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("可选：用途、到期时间、权限范围说明", text: $draft.note, axis: .vertical)
                                .lineLimit(2...4)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    .padding(6)
                }

                // Agent Policy Card
                GroupBox("Agent 安全策略（零明文盲注）") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: $draft.agentEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("允许 Agent 盲注访问")
                                    .font(.body.weight(.medium))
                                Text("开启后，Agent 仅能通过 `keybox fetch` / `keybox run` 使用此密钥，永远看不到明文。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        if draft.agentEnabled {
                            Divider()

                            Toggle(isOn: $draft.allowPlainRead) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("允许 Agent 读取明文（keybox get）")
                                        .font(.body.weight(.medium))
                                    Text("默认关闭。仅建议对普通 KV、测试键或低风险配置开启；高危 API Key 建议保持关闭并仅用盲注。")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            Toggle(isOn: $draft.requireApproval) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("每次使用需我审批确认")
                                        .font(.body.weight(.medium))
                                    Text("推荐用于生产环境或高额度密钥。每次调用都会弹窗或要求 Touch ID 确认。")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("允许发送的目标域名白名单（`keybox fetch` 强校验）")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                TextEditor(text: $domainsText)
                                    .font(.system(.body, design: .monospaced))
                                    .frame(minHeight: 72, maxHeight: 110)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                                    )

                                Text("每行一个域名（或用逗号分隔），例如：`api.openai.com`、`*.github.com`。留空时 `keybox fetch` 会默认拒绝该密钥。")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .confirmationDialog(
            "确定删除密钥「\(draft.key)」？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                viewModel.deleteEntry(draft)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后将从本地 vault.enc 中永久移除。")
        }
    }

    private func copyText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        viewModel.showStatus("已复制 CLI 命令模板。")
    }

    private func addTagsFromInput() {
        let parts = newTagInput
            .split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { String($0) }
        draft.tags = KeyValidator.normalizeTags(draft.tags + parts)
        newTagInput = ""
    }

    private func save() {
        localError = nil
        if !newTagInput.trimmingCharacters(in: .whitespaces).isEmpty {
            addTagsFromInput()
        }
        let parsedDomains = domainsText
            .split(whereSeparator: { $0 == "\n" || $0 == "," || $0 == "，" || $0 == " " })
            .map { String($0) }
        draft.allowedDomains = KeyValidator.normalizeDomains(parsedDomains)
        domainsText = draft.allowedDomains.joined(separator: "\n")

        if !viewModel.saveEntry(draft) {
            localError = viewModel.errorMessage
        }
    }
}
