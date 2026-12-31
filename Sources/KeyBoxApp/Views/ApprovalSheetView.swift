import SwiftUI

struct ApprovalSheetView: View {
    let request: ApprovalRequest
    let onDecision: (Bool) -> Void

    private var actionLabel: String {
        switch request.action {
        case "fetch":
            return "盲代理 HTTP 请求 (fetch)"
        case "run":
            return "盲注子进程执行 (run)"
        case "get":
            return "明文读取 (get) — 将返回密钥明文"
        case "set":
            return "写入/更新密钥 (set)"
        case "dotenv":
            return "生成 .env 文件 (dotenv)"
        case "import-env":
            return "批量导入 .env (import-env)"
        default:
            return request.action
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "hand.raised.shield.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Agent 请求使用密钥")
                        .font(.headline)
                    Text("密钥明文不会返回给 Agent，仅由 KeyBox 本地代为执行")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("操作类型")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(actionLabel)
                        .font(.body.weight(.medium))
                }
                GridRow {
                    Text("请求密钥")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(request.keys.joined(separator: ", "))
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                }
                GridRow {
                    Text("目标对象")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(request.target)
                        .font(.system(.callout, design: .monospaced))
                        .lineLimit(4)
                        .textSelection(.enabled)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Spacer()
                Button("拒绝", role: .cancel) {
                    onDecision(false)
                }
                .keyboardShortcut(.cancelAction)

                Button("允许本次") {
                    onDecision(true)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
    }
}
