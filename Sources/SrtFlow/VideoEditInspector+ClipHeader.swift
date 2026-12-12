import SwiftUI

// The selected clip's name and numbers. These are inline controls in the inspector,
// with no extra view or tooltip per selection. Copying them replaces the system
// pasteboard with plain text and never invokes the timeline's clip copy command.
@MainActor
struct InspectorClipHeader {
    enum Field {
        case name, library, clip

        var action: Text {
            switch self {
            case .name: Text("Copy name")
            case .library: Text("Copy library ID")
            case .clip: Text("Copy clip ID")
            }
        }
    }

    struct Receipt: Equatable {
        let clipID: UUID
        let field: Field
        let request = UUID()
    }

    let clip: EditClip
    let name: String
    let copied: Field?
    let copy: (Field, String) -> Void

    var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 2) {
                Image(systemName: clip.isAudioOnly ? "music.note" : (clip.isStillImage ? "photo" : "film"))
                    .frame(width: 16)
                    .foregroundStyle(AppThemePalette.current.secondaryText)
                button(.name, value: name)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) { details }
                VStack(alignment: .leading, spacing: 2) { details }
            }
            .padding(.leading, 18)
            .font(.system(size: 12))
            .foregroundStyle(AppThemePalette.current.secondaryText)
        }
    }

    @ViewBuilder private var details: some View {
        if let key = clip.remoteKey {
            button(.library, value: key)
        }
        button(.clip, value: AIShortIDs.prefix(of: clip.id))
        if let info = clip.info, !clip.isAudioOnly {
            Text(verbatim: "\(info.resolutionLabel) · \(MediaFormatting.duration(clip.assetDuration))")
                .font(.caption)
                .padding(.horizontal, 5)
        }
    }

    private func button(_ field: Field, value: String) -> some View {
        Button {
            copy(field, value)
        } label: {
            switch field {
            case .name:
                title(value).font(.system(size: 15, weight: .semibold))
            case .library:
                Text(verbatim: value)
            case .clip:
                Text("Clip \(value)")
            }
        }
        .buttonStyle(ClipHeaderButtonStyle(field: field, copied: copied == field))
        .accessibilityLabel(field.action)
        .accessibilityValue(Text(verbatim: value))
    }

    @ViewBuilder private func title(_ value: String) -> some View {
        if copied == .name {
            // Only the confirmation needs a second width at the same point size.
            ViewThatFits(in: .horizontal) {
                Text(verbatim: value)
                Text(verbatim: value).fontWidth(.condensed)
            }
        } else {
            Text(verbatim: value)
        }
    }
}

/// Crossing the header only redraws the button under the pointer.
private struct ClipHeaderButtonStyle: ButtonStyle {
    let field: InspectorClipHeader.Field
    let copied: Bool
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        // Like ForestStateToggleStyle, makeBody runs during the host's evaluation.
        // It has no separate view body to count in the preview performance check.
        let replace = field != .name && copied
        ZStack(alignment: .leading) {
            HStack(spacing: 4) {
                configuration.label
                if field == .name && copied {
                    confirmation.font(.system(size: 11, weight: .medium)).fixedSize()
                } else {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundStyle(AppThemePalette.current.secondaryText)
                        .opacity(hovered ? 1 : 0)
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .opacity(replace ? 0 : 1)
            // Measure both states so the neighbouring number never moves.
            if field != .name { confirmation.fontWeight(.medium).opacity(replace ? 1 : 0) }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(hovered ? AppThemePalette.current.selectionFill : .clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }

    private var confirmation: some View {
        HStack(spacing: 2) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
            Text("Copied")
        }
        .foregroundStyle(AppThemePalette.current.highlight)
        .lineLimit(1)
    }
}

extension VideoEditInspectorView {
    func clipHeader(_ clip: EditClip) -> some View {
        let id = clip.id
        return InspectorClipHeader(
            clip: clip, name: displayName(clip),
            copied: headerCopy?.clipID == id ? headerCopy?.field : nil,
            copy: { field, value in
                let board = NSPasteboard.general
                board.clearContents()
                guard board.setString(value, forType: .string) else { return }
                headerCopy = InspectorClipHeader.Receipt(clipID: id, field: field)
            }
        ).content
        .task(id: headerCopy) {
            guard let receipt = headerCopy, receipt.clipID == id else { return }
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled && headerCopy == receipt { headerCopy = nil }
        }
        .onChange(of: id) { clearHeaderFeedback() }
        .onDisappear { clearHeaderFeedback() }
    }

    private func clearHeaderFeedback() {
        if headerCopy != nil { headerCopy = nil }
    }
}
