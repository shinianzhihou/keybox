import KeyBoxCore
import SwiftUI

struct MainView: View {
    @ObservedObject var viewModel: VaultViewModel
    @FocusState private var searchFocused: Bool

    private var isCategorySelected: Bool {
        if case .category = viewModel.selection {
            return true
        }
        return false
    }

    private var sortedTags: [(name: String, count: Int)] {
        viewModel.tags.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } content: {
            entryList
                .navigationSplitViewColumnWidth(min: 290, ideal: 330, max: 440)
        } detail: {
            detailPane
                .navigationSplitViewColumnWidth(min: 440, ideal: 580)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    viewModel.beginCreatingNewEntry()
                } label: {
                    Label("新建", systemImage: "plus")
                }
                .help("新建密钥 (⌘N)")

                Button {
                    viewModel.showImportEnvSheet = true
                } label: {
                    Label("导入 .env", systemImage: "square.and.arrow.down")
                }
                .help("批量导入 .env / .dev.vars")

                Button {
                    viewModel.showDotEnvSheet = true
                } label: {
                    Label("生成 .env", systemImage: "doc.badge.gearshape")
                }
                .help("安全生成 .env 文件（0600 权限）")

                Button {
                    viewModel.showBatchManageSheet = true
                } label: {
                    Label("批量管理", systemImage: "checklist")
                }
                .help("批量修改分类、标签与 Agent 权限")

                Button {
                    viewModel.showAgentIntegrationSheet = true
                } label: {
                    Label("Agent Skill", systemImage: "sparkles")
                }
                .help("一键安装 CLI 与 Agent Skill 到本机各目录")

                Button {
                    viewModel.refreshAudit()
                    viewModel.showSettingsSheet = true
                } label: {
                    Label("设置与审计", systemImage: "gearshape")
                }
                .help("设置与审计日志")

                Button {
                    viewModel.lock()
                } label: {
                    Label("锁定", systemImage: "lock.fill")
                }
                .help("立即锁定密钥库 (⌘L)")
            }
        }
        .overlay(alignment: .bottom) {
            if let status = viewModel.statusMessage {
                Text(status)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.thinMaterial, in: Capsule())
                    .shadow(radius: 4, y: 2)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.statusMessage)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $viewModel.selection) {
                Section("视图") {
                    Label("全部密钥", systemImage: "key.fill")
                        .badge(viewModel.entries.count)
                        .tag(SidebarSelection.all)

                    Label("已开放给 Agent", systemImage: "cpu")
                        .badge(viewModel.agentEnabledCount)
                        .tag(SidebarSelection.agentEnabled)
                }

                if !viewModel.categories.isEmpty {
                    Section("分类") {
                        ForEach(viewModel.categories, id: \.name) { item in
                            Label(item.name, systemImage: "folder")
                                .lineLimit(1)
                                .badge(item.count)
                                .tag(SidebarSelection.category(item.name))
                        }
                    }
                }

                if !sortedTags.isEmpty {
                    Section("标签") {
                        ForEach(sortedTags, id: \.name) { item in
                            Label(item.name, systemImage: "tag")
                                .lineLimit(1)
                                .badge(item.count)
                                .tag(SidebarSelection.tag(item.name))
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            HStack(spacing: 8) {
                Circle()
                    .fill(.green)
                    .frame(width: 7, height: 7)
                Text("代理在线")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                Button {
                    viewModel.refreshAudit()
                    viewModel.showSettingsSheet = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("设置与审计日志")

                Button {
                    viewModel.lock()
                } label: {
                    Image(systemName: "lock.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("锁定密钥库 (⌘L)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
    }

    private var entryList: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TextField("搜索 Key、分类或标签 (⌘F)", text: $viewModel.searchText)
                        .textFieldStyle(.roundedBorder)
                        .focused($searchFocused)

                    Button {
                        searchFocused = true
                    } label: {
                        EmptyView()
                    }
                    .keyboardShortcut("f", modifiers: .command)
                    .frame(width: 0, height: 0)
                    .opacity(0)

                    Button {
                        viewModel.beginCreatingNewEntry()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("新建密钥 (⌘N)")
                }

                Text("共 \(viewModel.filteredEntries.count) 条")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider()

            if viewModel.filteredEntries.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "tray")
                        .font(.largeTitle)
                        .foregroundStyle(.tertiary)
                    Text("没有密钥")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("新建密钥") {
                        viewModel.beginCreatingNewEntry()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(viewModel.filteredEntries, selection: $viewModel.selectedEntryID) { entry in
                    EntryRowView(entry: entry, hideCategory: isCategorySelected)
                        .tag(entry.id)
                }
                .listStyle(.inset)
                .onChange(of: viewModel.selectedEntryID) { _, newValue in
                    if newValue != nil && viewModel.draftNewEntry != nil {
                        viewModel.draftNewEntry = nil
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var detailPane: some View {
        if let draft = viewModel.draftNewEntry {
            EntryEditorView(entry: draft, viewModel: viewModel, isNew: true)
                .id(draft.id)
        } else if let entry = viewModel.selectedEntry {
            EntryEditorView(entry: entry, viewModel: viewModel, isNew: false)
                .id(entry.id)
        } else {
            VStack(spacing: 12) {
                if let icon = AppIconLoader.loadImage() {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 68, height: 68)
                        .opacity(0.92)
                } else {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 42))
                        .foregroundStyle(.tertiary)
                }
                Text("选择左侧密钥查看或编辑")
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button("新建密钥") {
                        viewModel.beginCreatingNewEntry()
                    }
                    .buttonStyle(.bordered)

                    Button("导入 .env") {
                        viewModel.showImportEnvSheet = true
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct EntryRowView: View {
    let entry: SecretEntry
    let hideCategory: Bool

    private var hasDistinctEnvName: Bool {
        !entry.envName.isEmpty && entry.envName != entry.key
    }

    private var showCategoryPill: Bool {
        !hideCategory && !entry.category.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Row 1: Primary display name (envName if set, otherwise key) + agent status icon
            HStack(spacing: 6) {
                Text(entry.resolvedEnvName)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                if !entry.agentEnabled {
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .help("仅自己可见，未开放给 Agent")
                } else if entry.requireApproval {
                    Image(systemName: "hand.raised.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .help("已开放给 Agent（每次需审批）")
                } else {
                    Image(systemName: "cpu")
                        .font(.caption2)
                        .foregroundStyle(.green)
                        .help("已开放给 Agent（盲注模式）")
                }
            }

            // Row 2: Secondary internal KeyBox key name (only when different from envName)
            if hasDistinctEnvName {
                Text(entry.key)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            // Row 3: Category pill (hidden inside its own category view) + tags
            if showCategoryPill || !entry.tags.isEmpty {
                HStack(spacing: 5) {
                    if showCategoryPill {
                        Text(entry.category)
                            .font(.caption2)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }

                    ForEach(entry.tags.prefix(3), id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    if entry.tags.count > 3 {
                        Text("+\(entry.tags.count - 3)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, 5)
    }
}
