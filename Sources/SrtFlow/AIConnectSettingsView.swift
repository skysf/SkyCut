import SwiftUI

// Two equal columns keep every edition's own status and action in view. With an odd number of tiles the last row's
// second cell stays empty (user, 2026-12-05: kept for a later app): it gets the row line above it, like a tile, and the
// column line runs only beside a neighbour.
struct AIConnectSection: View {
    @ObservedObject private var setup = AIClientSetup.shared
    @Environment(\.displayScale) private var displayScale
    @State private var sheet: AIClientSetupSheet.Destination?

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        Section("AI apps") {
            if setup.helperURL == nil {
                Text("This copy of SkyCut has no AI helper inside, so AI apps cannot connect to it.")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0, alignment: .topLeading), count: 2), spacing: 0) {
                    ForEach(Array(AIConnectClient.allCases.enumerated()), id: \.element) { index, client in
                        tile(client)
                            .overlay(alignment: .top) { if index >= 2 { Divider() } }
                            .overlay(alignment: .trailing) {
                                if index.isMultiple(of: 2), index + 1 < AIConnectClient.allCases.count {
                                    Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1 / max(displayScale, 1))
                                        .allowsHitTesting(false).accessibilityHidden(true)
                                }
                            }
                    }
                    if !AIConnectClient.allCases.count.isMultiple(of: 2) {
                        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                            .overlay(alignment: .top) { Divider() }
                            .accessibilityHidden(true)
                    }
                }
                Button {
                    show(.other)
                } label: {
                    HStack {
                        Label("Connect other AI apps", systemImage: "plus")
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ai-connect-other")
                .instantHelp("Copy a chat instruction or the MCP configuration")
                AIReadGrantsList()
            }
            if sheet == nil, let message = setup.message {
                Text(verbatim: message)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .onAppear { setup.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in setup.refresh() }
        .sheet(item: $sheet) { destination in
            AIClientSetupSheet(destination: destination).appLanguage()
        }
    }

    private func tile(_ client: AIConnectClient) -> some View {
        AIClientTile(client: client, status: setup.statuses[client] ?? .notInstalled,
                     setup: setup, isBusy: setup.busy != nil, manualSetup: { show(.manual(client)) })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func show(_ destination: AIClientSetupSheet.Destination) {
        setup.message = nil
        sheet = destination
    }
}

/// 用户在对话里同意过「读这个文件」之后记下的地方：AI 再读这里的文件不问（方案第 34 条）。删一条 = 下次再问。
private struct AIReadGrantsList: View {
    @ObservedObject private var grants = AIReadGrants.shared

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        if !grants.paths.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("AI may also read these places without asking, because you allowed it once:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(grants.paths, id: \.self) { path in
                    HStack(spacing: 6) {
                        Text(verbatim: (path as NSString).abbreviatingWithTildeInPath)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Button("Forget") { grants.remove(path) }
                            .controlSize(.small)
                            .instantHelp("Ask again before AI reads files here")
                    }
                }
            }
        }
    }
}
