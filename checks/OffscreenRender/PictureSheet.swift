import AppKit
@testable import SrtFlow

// Picture sheets for the off-screen renders: the pictures of one language and look side by side, three to a row, each with its
// name above it, so a person can look at a whole set at once. Shared by scripts/render-project-versions.sh (the round's
// receipt), scripts/render-code-shots.sh and scripts/render-neural-engine.sh; moved here from checks/ProjectVersionsUI/
// ReceiptRender.swift on 2026-12-18 (its second use), each picture drawn at two pixels a point. Not the motion presets'
// frame grid (checks/MotionPresetUI's ContactSheet: a preview beside its export, row by row). Only images, no verdicts.

@MainActor
enum PictureSheet {
    /// The pictures side by side, three to a row, each with its name above it.
    static func make(_ files: [URL], to file: URL, title: String) throws {
        let images = files.compactMap { NSImage(contentsOf: $0).flatMap { $0.representations.first as? NSBitmapImageRep } }
        guard images.count == files.count, !images.isEmpty else { throw AIToolError("could not read the pictures for \(title)") }
        // Every picture at two pixels a point, on whichever screen it was captured (a 1x screen gives half the pixels: the
        // render's windows follow the main screen, which follows the person's focus).
        let sizes = images.map { image -> (width: Int, height: Int) in
            guard image.size.width > 0, image.size.height > 0 else { return (image.pixelsWide, image.pixelsHigh) }
            return (Int((image.size.width * 2).rounded()), Int((image.size.height * 2).rounded()))
        }
        let columns = 3, gap = 40, caption = 44
        let cell = (width: sizes.map(\.width).max()!, height: sizes.map(\.height).max()! + caption)
        let rows = (images.count + columns - 1) / columns
        let size = NSSize(width: columns * cell.width + (columns + 1) * gap, height: rows * cell.height + (rows + 1) * gap + caption)
        guard let sheet = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            throw AIToolError("could not make \(file.lastPathComponent)")
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
        NSColor(white: 0.5, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 26, weight: .semibold), .foregroundColor: NSColor.white]
        (title as NSString).draw(at: NSPoint(x: gap, y: Int(size.height) - gap - 26), withAttributes: label)
        for (index, image) in images.enumerated() {
            let column = index % columns, row = index / columns
            let x = gap + column * (cell.width + gap)
            let top = Int(size.height) - gap - caption - row * (cell.height + gap)
            (files[index].deletingPathExtension().lastPathComponent as NSString)
                .draw(at: NSPoint(x: x, y: top - 30), withAttributes: label)
            let drawn = sizes[index]
            image.draw(in: NSRect(x: x, y: top - caption - drawn.height, width: drawn.width, height: drawn.height))
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let png = sheet.representation(using: .png, properties: [:]) else { throw AIToolError("could not encode \(file.lastPathComponent)") }
        try png.write(to: file)
        print("rendered \(file.lastPathComponent) \(Int(size.width))x\(Int(size.height))")
    }
}
