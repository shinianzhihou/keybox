import AppKit
import Foundation
import KeyBoxCore

let cliCommands: Set<String> = [
    "init",
    "list",
    "info",
    "categories",
    "tags",
    "set",
    "get",
    "run",
    "fetch",
    "dotenv",
    "envfile",
    "import-env",
    "install-skill",
    "audit",
    "help",
    "--help",
    "-h",
    "--version",
    "-v"
]

let args = Array(CommandLine.arguments.dropFirst())

func launchGUI() {
    // Single-instance guard so two GUI processes never fight over broker.sock.
    let myPID = ProcessInfo.processInfo.processIdentifier
    if let existing = NSRunningApplication.runningApplications(withBundleIdentifier: "local.keybox.app")
        .first(where: { $0.processIdentifier != myPID }) {
        existing.activate(options: [.activateAllWindows])
        exit(0)
    }
    KeyBoxApp.main()
}

if let first = args.first {
    if cliCommands.contains(first) {
        let code = CLIRunner.run(arguments: args)
        exit(code)
    } else if first == "export" || first == "dump" || first == "show" || first == "print" {
        fputs("安全限制：KeyBox CLI 不提供批量导出或打印密钥的命令（\(first)）。\n请改用 `keybox fetch` / `keybox run` 盲注，或对已授权条目使用 `keybox get <KEY>`。\n", stderr)
        exit(2)
    } else if first == "gui" || first.hasPrefix("-psn_") {
        launchGUI()
    } else {
        fputs("未知命令：\(first)\n运行 `keybox help` 查看可用命令，或运行 `keybox gui` 打开桌面应用。\n", stderr)
        exit(2)
    }
} else {
    launchGUI()
}
