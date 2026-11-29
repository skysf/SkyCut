import SwiftUI

// One installed or available edition, with the same space for its status as its neighbour.
struct AIClientTile: View {
    let client: AIConnectClient
    let status: AIClientSetup.Status
    let setup: AIClientSetup
    let isBusy: Bool
    let manualSetup: () -> Void

    private static let logos: [String: NSImage] = {
        var images: [String: NSImage] = [:]
        for name in Set(AIConnectClient.allCases.map(\.iconName)) {
            if let url = AppResources.url(named: "ai-client-\(name).png") { images[name] = NSImage(contentsOf: url) }
        }
        return images
    }()

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                if let image = Self.logos[client.iconName] {
                    Image(nsImage: image).resizable().scaledToFit()
                        .padding(client == .antigravity ? 3 : 0)
                        .frame(width: 24, height: 24)
                        .background(.white, in: RoundedRectangle(cornerRadius: 6))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                }
                Text(LocalizedStringKey(client.title)).font(.body.weight(.medium))
            }
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 6, height: 6).accessibilityHidden(true)
                Text(LocalizedStringKey(statusTitle)).font(.caption)
                    .foregroundStyle(tint).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                action.controlSize(.small).disabled(isBusy)
            }
            .frame(minHeight: 24)
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai-client-" + client.rawValue)
    }

    private var statusTitle: String {
        switch status {
        case .connected: return "Connected"
        case .notInstalled: return "Not installed"
        case .notConnected: return "Not connected"
        case .connectedElsewhere: return "Connected to another copy"
        case .connectedAsking: return "Connected · asks each time"
        case .manualSetup: return "Manual setup"
        case .awaitingVerification: return "Awaiting verification"
        case .verifiedThisSession: return "Verified this session"
        }
    }

    private var tint: Color {
        switch status {
        case .connected, .verifiedThisSession: return AppThemePalette.current.accent
        case .connectedElsewhere, .connectedAsking: return .orange
        default: return .secondary
        }
    }

    @ViewBuilder private var action: some View {
        switch status {
        case .notInstalled: EmptyView()
        case .manualSetup, .awaitingVerification, .verifiedThisSession:
            Button("Set up…", action: manualSetup)
                .instantHelp("Open the local connector instructions for this app")
        case .connected:
            Button("Disconnect") { Task { await setup.disconnect(client) } }
                .instantHelp("Remove SkyCut from this app's MCP settings")
        case .notConnected, .connectedAsking, .connectedElsewhere:
            if setup.canConnect(client) {
                Button("Connect") { Task { await setup.connect(client) } }
                    .instantHelp("Add SkyCut to this app’s MCP settings")
            } else if let prompt = setup.setupPrompt(for: client) {
                Button("Copy Prompt") {
                    setup.copy(prompt, confirmation: String(format: L10n("Copied. Paste it into %@."), L10n(client.title)))
                }
                .instantHelp("Copy a message you can paste into this app so it connects SkyCut itself")
            }
        }
    }
}
