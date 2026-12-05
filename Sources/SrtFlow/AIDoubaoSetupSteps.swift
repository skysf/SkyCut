import SwiftUI

// Doubao Work's three setup steps in Connect AI (the sheet: AIClientSetupSheet). Doubao's own labels stay in Chinese,
// exactly as Doubao 2.38–2.39 shows them, in every language; English and Spanish add a short gloss. The labels, the
// connector dialog's fields and why a new work task is needed: docs/architecture/ai-control-mcp.md section 6.
struct AIDoubaoSetupSteps: View {
    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                number(1)
                Text("Open a work task: click 「新工作任务」 (New work task) in the sidebar. On the new chat page you can also click 「工作」 (Work) in the middle; inside a chat, click 「豆包」 (Doubao) at the top left, then 「豆包工作」 (Doubao Work). The bar under the message box must say 「本地电脑」 (Local computer), not 「云电脑」 (Cloud computer) or 「对话」 (Chat).")
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                number(2)
                Text("Add the connector: 「插件 · 技能」 (Plugins · Skills) › 「+ 添加」 (Add, top right) › 「新建自定义连接器」 (New custom connector). Set 「服务器名称」 (Server name) to skycut and 「传输类型」 (Transport type) to STDIO, paste the program path into 「命令」 (Command), leave 「参数」 (Arguments) empty, and click 「保存」 (Save).")
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                number(3)
                Text("Start a new work task (a task that was already open doesn't see a new connector) and paste the copied text. Once it reads the open projects, SkyCut shows “Verified this session”.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
    }

    private func number(_ step: Int) -> some View {
        Text(verbatim: "\(step).").monospacedDigit().foregroundStyle(.secondary)
    }
}
