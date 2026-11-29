import SwiftUI

// The same two clipboard formats serve other clients and the two manual Doubao connectors.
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
            if let client = destination.client {
                Text(client == .doubao ? LocalizedStringKey("In Doubao Desktop, choose Work Mode and Local Computer. Use a custom STDIO connector if prompted.")
                                      : LocalizedStringKey("In Doubao Work, select Local Computer for the task. Use a custom STDIO connector if prompted."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Button {
                if let prompt = setup.universalPrompt {
                    setup.copy(prompt, confirmation: L10n("Copied. Paste it into your AI chat."), for: destination.client)
                }
            } label: {
                option("Copy to AI chat", subtitle: "Paste into the chat and ask the app to connect.", icon: "bubble.left")
            }
            .accessibilityIdentifier("ai-copy-chat").instantHelp("Copy a chat instruction with this SkyCut’s helper path")
            Button {
                if let config = setup.genericConfiguration {
                    setup.copy(config, confirmation: L10n("Copied the configuration."), for: destination.client)
                }
            } label: {
                option("Copy MCP configuration", subtitle: "Import this JSON in the app’s MCP settings.", icon: "curlybraces")
            }
            .accessibilityIdentifier("ai-copy-json").instantHelp("Copy the JSON for a local stdio server")
            if let message = setup.message {
                Text(verbatim: message).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .padding(20).frame(width: 385)
        .onExitCommand { dismiss() }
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
