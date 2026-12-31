import AppKit
import KeyBoxCore
import SwiftUI

struct ImportEnvSheet: View {
    @ObservedObject var viewModel: VaultViewModel
    @Environment(\.dismiss) private var dismiss

    struct Row: Identifiable {
        let id = UUID()
        var selected = true
        var envName: String
        var keyName: String
        let value: String
    }

    @State private var sourcePath: String?
    @State private var rows: [Row] = []
    @State private var prefix = ""
    @State private var category = ""
    @State private var tagsInput = ""
    @State private var agentEnabled = true
    @State private var allowPlainRead = false
    @State private var requireApproval = false
    @State private var localError: String?

    private var selectedRows: [Row] {
        rows.filter(\.selected)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("批量导入 .env / .dev.vars")
                        .font(.title3.bold())
                    Text("一次读取并原子加密写入 vault.enc，不重复弹窗授权，且界面不回显明文值。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            HStack {
                Button {
                    pickFile()
                } label: {
                    Label("选择 .env 文件...", systemImage: "doc.text")
                }
                .buttonStyle(.borderedProminent)

                if let sourcePath {
                    Text(sourcePath)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("未选择文件")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
            }

            GroupBox("批量设置") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("分类（推荐填项目名）").font(.caption).foregroundStyle(.secondary)
                            TextField("例如 my-app", text: $category)
                                .textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Key 名前缀（可选）").font(.caption).foregroundStyle(.secondary)
                            TextField("例如 myapp_", text: $prefix)
                                .font(.system(.body, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: prefix) { _, newPrefix in
                                    for i in rows.indices {
                                        rows[i].keyName = DotEnvEngine.makeKeyName(prefix: newPrefix, envName: rows[i].envName)
                                    }
                                }
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("标签（逗号分隔）").font(.caption).foregroundStyle(.secondary)
                            TextField("例如 dev, api", text: $tagsInput)
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    HStack(spacing: 16) {
                        Toggle("允许 Agent 盲注访问", isOn: $agentEnabled)
                        Toggle("允许明文读取 (get)", isOn: $allowPlainRead)
                            .disabled(!agentEnabled)
                        Toggle("每次需审批", isOn: $requireApproval)
                            .disabled(!agentEnabled)
                    }
                    .font(.caption)
                }
                .padding(6)
            }

            if rows.isEmpty {
                VStack {
                    Spacer()
                    Text("请选择一个 .env 或 .dev.vars 文件以预览将导入的变量")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                List($rows) { $row in
                    HStack(spacing: 10) {
                        Toggle("", isOn: $row.selected)
                            .labelsHidden()

                        TextField("环境变量名", text: $row.envName)
                            .font(.system(.body, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                            .frame(minWidth: 160)

                        Image(systemName: "arrow.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)

                        TextField("KeyBox Key 名", text: $row.keyName)
                            .font(.system(.body, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                            .frame(minWidth: 180)

                        Text("\(row.value.count) 字符")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .frame(width: 64, alignment: .trailing)
                    }
                }
                .listStyle(.inset)
                .frame(minHeight: 210)
            }

            if let error = localError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Text("将导入 \(selectedRows.count) 条")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") { dismiss() }
                Button {
                    performImport()
                } label: {
                    Label("批量导入 (\(selectedRows.count))", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedRows.isEmpty)
            }
        }
        .padding(18)
        .frame(minWidth: 680, minHeight: 520)
    }

    private func pickFile() {
        localError = nil
        let panel = NSOpenPanel()
        panel.title = "选择要导入的 .env 文件"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            let pairs = DotEnvEngine.parseEnvFile(content)
            sourcePath = url.path
            rows = pairs.map { pair in
                Row(
                    selected: true,
                    envName: pair.name,
                    keyName: DotEnvEngine.makeKeyName(prefix: prefix, envName: pair.name),
                    value: pair.value
                )
            }
            if category.isEmpty {
                let folder = url.deletingLastPathComponent().lastPathComponent
                if !folder.isEmpty && folder != "/" {
                    category = folder
                }
            }
            if rows.isEmpty {
                localError = "文件中未解析到任何合法的 KEY=VALUE 变量。"
            }
        } catch {
            localError = "读取文件失败：\(error.localizedDescription)"
        }
    }

    private func performImport() {
        localError = nil
        let items = selectedRows.map {
            BrokerImportEnvItem(key: $0.keyName, envName: $0.envName, value: $0.value)
        }
        let tags = tagsInput
            .split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { String($0) }

        if viewModel.importEntriesFromGUI(
            items: items,
            category: category,
            tags: tags,
            agentEnabled: agentEnabled,
            allowPlainRead: agentEnabled && allowPlainRead,
            requireApproval: agentEnabled && requireApproval
        ) {
            dismiss()
        } else {
            localError = viewModel.errorMessage
        }
    }
}
