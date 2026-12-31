import AppKit
import SwiftUI

enum AppIconLoader {
    static func loadImage() -> NSImage? {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return nil
    }
}

struct KeyBoxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel = VaultViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("KeyBox", id: "main") {
            RootView(viewModel: viewModel)
                .frame(minWidth: 960, minHeight: 600)
                .onAppear {
                    appDelegate.onTerminate = {
                        MainActor.assumeIsolated {
                            viewModel.shutdown()
                        }
                    }
                    appDelegate.onReopen = {
                        MainActor.assumeIsolated {
                            showMainWindow()
                        }
                    }
                    if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
                       let icon = NSImage(contentsOf: url) {
                        NSApp.applicationIconImage = icon
                    }
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .defaultSize(width: 1140, height: 740)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建密钥") {
                    if viewModel.isUnlocked {
                        viewModel.beginCreatingNewEntry()
                    }
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!viewModel.isUnlocked)
            }
            CommandGroup(after: .appSettings) {
                Button("导入 .env 文件...") {
                    showMainWindow()
                    viewModel.showImportEnvSheet = true
                }
                .disabled(!viewModel.isUnlocked)

                Button("生成 .env 文件...") {
                    showMainWindow()
                    viewModel.showDotEnvSheet = true
                }
                .disabled(!viewModel.isUnlocked)

                Button("批量管理...") {
                    showMainWindow()
                    viewModel.showBatchManageSheet = true
                }
                .disabled(!viewModel.isUnlocked)

                Button("安装 Agent Skill 与 CLI...") {
                    showMainWindow()
                    viewModel.showAgentIntegrationSheet = true
                }

                Divider()

                Button("锁定密钥库") {
                    viewModel.lock()
                }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(!viewModel.isUnlocked)
            }
        }

        MenuBarExtra {
            menuBarContent
        } label: {
            Image(systemName: viewModel.isUnlocked ? "key.fill" : "lock.fill")
        }
    }

    @ViewBuilder
    private var menuBarContent: some View {
        if viewModel.isUnlocked {
            Text("KeyBox 已解锁 · \(viewModel.entries.count) 条密钥（代理在线）")
            Divider()
            Button("打开 KeyBox 窗口") {
                showMainWindow()
            }
            Button("导入 .env 文件...") {
                showMainWindow()
                viewModel.showImportEnvSheet = true
            }
            Button("生成 .env 文件...") {
                showMainWindow()
                viewModel.showDotEnvSheet = true
            }
            Button("批量管理...") {
                showMainWindow()
                viewModel.showBatchManageSheet = true
            }
            Divider()
            Button("立即锁定") {
                viewModel.lock()
            }
        } else {
            Text("KeyBox 已锁定（代理离线）")
            Divider()
            Button("打开 KeyBox 窗口") {
                showMainWindow()
            }
            if viewModel.vaultExists && viewModel.hasStoredTouchIDKey && viewModel.canUseTouchID {
                Button("Touch ID 快速解锁") {
                    viewModel.unlockWithTouchID()
                }
            }
        }
        Button("安装 Agent Skill 与 CLI...") {
            showMainWindow()
            viewModel.showAgentIntegrationSheet = true
        }
        Divider()
        Button("退出 KeyBox") {
            NSApp.terminate(nil)
        }
    }

    private func showMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?
    var onReopen: (() -> Void)?

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }

    // Keep KeyBox running in the menu bar when the main window is closed so broker.sock stays online.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            onReopen?()
        }
        return true
    }
}

struct RootView: View {
    @ObservedObject var viewModel: VaultViewModel

    var body: some View {
        Group {
            if viewModel.isUnlocked {
                MainView(viewModel: viewModel)
            } else {
                LockView(viewModel: viewModel)
            }
        }
        .sheet(item: $viewModel.pendingApproval) { request in
            ApprovalSheetView(request: request) { allowed in
                viewModel.resolveApproval(allow: allowed)
            }
        }
        .sheet(isPresented: $viewModel.showSettingsSheet) {
            SettingsAuditView(viewModel: viewModel)
                .frame(minWidth: 640, minHeight: 500)
        }
        .sheet(isPresented: $viewModel.showDotEnvSheet) {
            DotEnvGeneratorSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showImportEnvSheet) {
            ImportEnvSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showBatchManageSheet) {
            BatchManageSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showAgentIntegrationSheet) {
            AgentIntegrationSheet()
        }
    }
}
