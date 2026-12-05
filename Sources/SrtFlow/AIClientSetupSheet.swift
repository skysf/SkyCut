import SwiftUI

// Connect AI's setup sheets. "Connect other AI apps": a chat instruction with this SkyCut's helper path, or the JSON.
// Doubao Work (the manual tile): its three steps, the program path for Doubao's 「命令」 and a read-only chat text; no JSON,
// Doubao's connector dialog has no import (docs/architecture/ai-control-mcp.md section 6).
struct AIClientSetupSheet: View {
    enum Destination: Identifiable {
        case other, manual(AIConnectClient)

        var client: AIConnectClient? {
            if case .manual(let client) = self { return client }
            return nil
        }
        var id: String { client?.rawValue ?? "other" }
    }

    let destination: Destination
    @ObservedObject private var setup = AIClientSetup.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if let client = destination.client {
                    Text(verbatim: String(format: L10n("Connect %@"), L10n(client.title)))
                } else { Text("Connect other AI apps") }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Close"))
                    .instantHelp("Close this panel")
            }.font(.headline)
            if destination.client == .doubaoWork { doubaoCopies } else { otherCopies }
            if let message = setup.message {
                Text(verbatim: message).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .padding(20).frame(width: destination.client == .doubaoWork ? 430 : 385)
        .onExitCommand { dismiss() }
    }

    @ViewBuilder private var doubaoCopies: some View {
        AIDoubaoSetupSteps()
        Button {
            if let command = setup.doubaoCommand {
                setup.copy(command, confirmation: String(format: L10n("Copied the program path for 「命令」 (Command):\n%@"), command), for: .doubaoWork)
            }
        } label: {
            option("Copy program path", subtitle: "Paste it into 「命令」 (Command) in step 2.", icon: "terminal")
        }
        .accessibilityIdentifier("ai-copy-command").instantHelp("Copy this SkyCut’s helper path for Doubao’s 「命令」 (Command)")
        Button {
            setup.copy(setup.doubaoPrompt, confirmation: L10n("Copied. Paste it into Doubao's 「工作任务 · 本地电脑」 (Work task · Local computer), not into a 「对话」 (Chat)."), for: .doubaoWork)
        } label: {
            option("Copy message for Doubao", subtitle: "Paste it into a new work task in step 3.", icon: "bubble.left")
        }
        .accessibilityIdentifier("ai-copy-chat").instantHelp("Copy a message that only reads the open projects through the skycut connector")
    }

    @ViewBuilder private var otherCopies: some View {
        Button {
            if let prompt = setup.universalPrompt {
                setup.copy(prompt, confirmation: L10n("Copied. Paste it into your AI chat."))
            }
        } label: {
            option("Copy to AI chat", subtitle: "Paste into the chat and ask the app to connect.", icon: "bubble.left")
        }
        .accessibilityIdentifier("ai-copy-chat").instantHelp("Copy a chat instruction with this SkyCut’s helper path")
        Button {
            if let config = setup.genericConfiguration {
                setup.copy(config, confirmation: L10n("Copied the configuration."))
            }
        } label: {
            option("Copy MCP configuration", subtitle: "Import this JSON in the app’s MCP settings.", icon: "curlybraces")
        }
        .accessibilityIdentifier("ai-copy-json").instantHelp("Copy the JSON for a local stdio server")
    }

    private func option(_ title: LocalizedStringKey, subtitle: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 25).foregroundStyle(AppThemePalette.current.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Image(systemName: "doc.on.doc").foregroundStyle(.secondary)
        }
        .padding(6).contentShape(Rectangle())
    }
}
