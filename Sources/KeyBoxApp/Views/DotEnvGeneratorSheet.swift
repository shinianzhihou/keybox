import AppKit
import KeyBoxCore
import SwiftUI

struct DotEnvGeneratorSheet: View {
    @ObservedObject var viewModel: VaultViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedIDs: Set<UUID> = []
    @State private var envNameOverrides: [UUID: String] = [:]
    @State private var mergeIntoExisting = true
    @State private var searchText = ""
    @State private var localError: String?

    private var filteredEntries: [SecretEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return viewModel.entries
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .filter { entry in
                guard !query.isEmpty else { return true }
                return entry.key.lowercased().contains(query)
                    || entry.resolvedEnvName.lowercased().contains(query)
                    || entry.category.lowercased().contains(query)
                    || entry.tags.contains(where: { $0.lowercased().contains(query) })
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("生成 .env 文件")
                        .font(.title3.bold())
                    Text("勾选密钥并自定义目标环境变量名，生成的文件权限将自动设为 0600。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: 8) {
                TextField("筛选 Key / 分类 / 标签", text: $searchText)
                    .textFieldStyle(.roundedBorder)

                Button("全选") {
                    selectedIDs = Set(filteredEntries.map(\.id))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("仅选 Agent 已开放") {
                    selectedIDs = Set(viewModel.entries.filter(\.agentEnabled).map(\.id))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("清空") {
                    selectedIDs.removeAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if viewModel.entries.isEmpty {
                VStack {
                    Spacer()
                    Text("密钥库暂无条目")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                List(filteredEntries) { entry in
                    HStack(spacing: 10) {
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { selectedIDs.contains(entry.id) },
                                set: { isOn in
                                    if isOn {
                                        selectedIDs.insert(entry.id)
                                    } else {
                                        selectedIDs.remove(entry.id)
                                    }
                                }
                            )
                        )
                        .labelsHidden()

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(entry.key)
                                    .font(.system(.body, design: .monospaced).weight(.medium))
                                if !entry.category.isEmpty {
                                    Text(entry.category)
                                        .font(.caption2)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            if !entry.tags.isEmpty {
                                Text(entry.tags.map { "#\($0)" }.joined(separator: " "))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(minWidth: 160, alignment: .leading)

                        Image(systemName: "arrow.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)

                        TextField(
                            "环境变量名",
                            text: Binding(
                                get: { envNameOverrides[entry.id] ?? entry.resolvedEnvName },
                                set: { envNameOverrides[entry.id] = $0 }
                            )
                        )
                        .font(.system(.body, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
                .frame(minHeight: 240)
            }

            Toggle("合并到已有 .env 文件（保留注释与其他非密钥变量）", isOn: $mergeIntoExisting)
                .font(.callout)

            if let error = localError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Text("已选 \(selectedIDs.count) 项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") {
                    dismiss()
                }
                Button {
                    exportDotEnv()
                } label: {
                    Label("选择位置并生成 .env", systemImage: "doc.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedIDs.isEmpty)
            }
        }
        .padding(18)
        .frame(minWidth: 640, minHeight: 460)
        .onAppear {
            for entry in viewModel.entries {
                if envNameOverrides[entry.id] == nil {
                    envNameOverrides[entry.id] = entry.resolvedEnvName
                }
            }
            if selectedIDs.isEmpty {
                selectedIDs = Set(viewModel.entries.filter(\.agentEnabled).map(\.id))
            }
        }
    }

    private func exportDotEnv() {
        localError = nil
        var mappings: [DotEnvMapping] = []
        let ordered = viewModel.entries
            .filter { selectedIDs.contains($0.id) }
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }

        for entry in ordered {
            let rawEnv = (envNameOverrides[entry.id] ?? entry.resolvedEnvName)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                try KeyValidator.validateEnvName(rawEnv, allowEmpty: false)
            } catch {
                localError = error.localizedDescription
                return
            }
            mappings.append(DotEnvMapping(envName: rawEnv, keyName: entry.key))
        }

        let panel = NSSavePanel()
        panel.title = "选择 .env 文件保存位置"
        panel.nameFieldStringValue = ".env"
        panel.showsHiddenFiles = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        if viewModel.generateDotEnvFromGUI(mappings: mappings, to: url, merge: mergeIntoExisting) {
            dismiss()
        } else {
            localError = viewModel.errorMessage
        }
    }
}
