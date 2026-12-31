import KeyBoxCore
import SwiftUI

struct BatchManageSheet: View {
    @ObservedObject var viewModel: VaultViewModel
    @Environment(\.dismiss) private var dismiss

    enum TriState: String, CaseIterable, Identifiable {
        case keep = "保持不变"
        case enable = "开启"
        case disable = "关闭"
        var id: String { rawValue }
        var boolValue: Bool? {
            switch self {
            case .keep: return nil
            case .enable: return true
            case .disable: return false
            }
        }
    }

    @State private var categoryFilter = ""
    @State private var searchText = ""
    @State private var selectedIDs: Set<UUID> = []

    @State private var updateCategory = false
    @State private var newCategory = ""
    @State private var addTagsInput = ""
    @State private var removeTagsInput = ""
    @State private var agentPolicy: TriState = .keep
    @State private var plainPolicy: TriState = .keep
    @State private var approvalPolicy: TriState = .keep
    @State private var showDeleteConfirm = false

    private var filteredEntries: [SecretEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return viewModel.entries
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .filter { entry in
                if !categoryFilter.isEmpty && entry.category.caseInsensitiveCompare(categoryFilter) != .orderedSame {
                    return false
                }
                guard !query.isEmpty else { return true }
                return entry.key.lowercased().contains(query)
                    || entry.category.lowercased().contains(query)
                    || entry.tags.contains(where: { $0.lowercased().contains(query) })
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("批量管理密钥")
                        .font(.title3.bold())
                    Text("一次性修改多个条目的分类、标签或 Agent 权限（单次原子保存）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: 8) {
                Picker("分类筛选", selection: $categoryFilter) {
                    Text("全部分类").tag("")
                    ForEach(viewModel.allCategoryNames, id: \.self) { cat in
                        Text(cat).tag(cat)
                    }
                }
                .frame(width: 170)

                TextField("搜索 Key 或标签", text: $searchText)
                    .textFieldStyle(.roundedBorder)

                Button("全选当前") {
                    selectedIDs.formUnion(filteredEntries.map(\.id))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("清空") {
                    selectedIDs.removeAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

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

                    Text(entry.key)
                        .font(.system(.body, design: .monospaced))
                    Spacer()
                    if !entry.category.isEmpty {
                        Text(entry.category)
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(entry.agentEnabled ? (entry.requireApproval ? "Agent:审批" : "Agent:开") : "Agent:关")
                        .font(.caption2)
                        .foregroundStyle(entry.agentEnabled ? .green : .secondary)
                    Text(entry.allowPlainRead ? "明文:开" : "明文:关")
                        .font(.caption2)
                        .foregroundStyle(entry.allowPlainRead ? .orange : .secondary)
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 190)

            GroupBox("对所选 \(selectedIDs.count) 项执行修改") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Toggle("修改分类为：", isOn: $updateCategory)
                            .fixedSize()
                        TextField("输入新分类（留空清空分类）", text: $newCategory)
                            .textFieldStyle(.roundedBorder)
                            .disabled(!updateCategory)
                    }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("追加标签（逗号分隔）").font(.caption).foregroundStyle(.secondary)
                            TextField("例如 prod, critical", text: $addTagsInput)
                                .textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("移除标签（逗号分隔）").font(.caption).foregroundStyle(.secondary)
                            TextField("例如 temp, demo", text: $removeTagsInput)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    HStack(spacing: 16) {
                        Picker("Agent 访问", selection: $agentPolicy) {
                            ForEach(TriState.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Picker("明文读取 (get)", selection: $plainPolicy) {
                            ForEach(TriState.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Picker("每次需审批", selection: $approvalPolicy) {
                            ForEach(TriState.allCases) { Text($0.rawValue).tag($0) }
                        }
                    }
                    .font(.caption)
                }
                .padding(6)
            }

            HStack {
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Label("删除所选 (\(selectedIDs.count))", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .disabled(selectedIDs.isEmpty)

                Spacer()

                Button("取消") { dismiss() }
                Button {
                    apply()
                } label: {
                    Label("应用修改 (\(selectedIDs.count))", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedIDs.isEmpty)
            }
        }
        .padding(18)
        .frame(minWidth: 680, minHeight: 540)
        .confirmationDialog(
            "确定批量删除选中的 \(selectedIDs.count) 条密钥？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("确认删除", role: .destructive) {
                viewModel.batchDelete(ids: selectedIDs)
                selectedIDs.removeAll()
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后将从本地 vault.enc 中永久移除。")
        }
    }

    private func apply() {
        let addTags = addTagsInput.split(whereSeparator: { $0 == "," || $0 == "，" }).map { String($0) }
        let removeTags = removeTagsInput.split(whereSeparator: { $0 == "," || $0 == "，" }).map { String($0) }
        if viewModel.applyBatchUpdate(
            ids: selectedIDs,
            category: updateCategory ? newCategory : nil,
            addTags: addTags,
            removeTags: removeTags,
            agentEnabled: agentPolicy.boolValue,
            allowPlainRead: plainPolicy.boolValue,
            requireApproval: approvalPolicy.boolValue
        ) {
            dismiss()
        }
    }
}
