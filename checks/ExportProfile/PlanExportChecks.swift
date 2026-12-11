import AVFoundation
import CoreGraphics
import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// PlanChecks step 3: export_video and quick_review decide by the real snapshot at their project's line and by the licence when
// the encode starts (PR #603 review round 3). Each case holds one queue while something changes, then reads the start and finish
// answers and the delivered file (the logo's pixels, PlanPixels; a picture or sound only):
// - the project's line (a router whose line for the project is held): video → sound-only while it waits, the account being
//   checked: delivered as sound; sound-only → video, being checked: account_checking before the claim, no file; free → Pro and
//   Pro → free while it waits: the file has the logo of the licence at its start;
// - the encode queue (another export holding it): free → Pro and Pro → free while queued (the answer says the watermark is decided
//   at the start); the project switched to sound-only, or to video while the account is being checked: the snapshot is delivered;
// - the account being checked when the encode starts: the job fails with the retry details, writes no file and frees its name (the
//   next export to that path gets it), and the file already at the path keeps its bytes; the same when the encode queue was free
//   (a direct export with a held destination: the call itself answers account_checking);
// - a free export that sees Pro land before its file is delivered still says what it was started with (the job keeps it).
@MainActor enum PlanExportChecks {
    static func run(root: URL, video: TimelineState, sound: TimelineState, require: (Bool, String) -> Void) async {
        guard let pictures = PlanRouter.background(root: root, name: "plan-export-video", state: video),
              let voice = PlanRouter.background(root: root, name: "plan-export-sound", state: sound) else {
            return require(false, "two background projects for the export checks: \(OpenProjects.shared.failure ?? "")")
        }
        defer {
            _ = OpenProjects.shared.close(pictures)
            _ = OpenProjects.shared.close(voice)
        }
        let states = States(video: video, sound: sound)
        for preset in ["final", "quick_review"] {
            let at = Place(root: root, preset: preset, pictures: pictures, voice: voice, states: states)
            await PlanExportLine.run(at, require: require)
            await PlanExportQueue.run(at, require: require)
        }
        await PlanExportQueue.refusedAsItStarts(root: root, pictures: pictures, require: require)
        await keptFromTheStart(root: root, pictures: pictures, require: require)
        await PlanExport.settle(.me(plan: "pro", watermark: false))
    }

    /// The watermark is decided when the export starts and kept for its job: a free export that sees Pro land before its file is
    /// delivered (held there) still says, when done, what it was started with.
    private static func keptFromTheStart(root: URL, pictures: VideoEditProject, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared, exporter = VideoEditExporter.shared
        await PlanExport.settle(.me(plan: "free", watermark: true))
        PlanGate.delivery.hold(true)
        ExportDelivery.beforeMoveForChecks = { PlanGate.delivery.waitWhileHeld() }
        defer { ExportDelivery.beforeMoveForChecks = nil }
        let started = await PlanRouter.call(.exportVideo, PlanExport.arguments(root, "plan-kept", "quick_review", pictures), session: PlanExport.session)
        let note = started.payload?["watermark"]?.stringValue
        await PlanExport.settle(.me(plan: "pro", watermark: false))
        require(account.license.plan == .pro && exporter.isExporting, "Pro lands while the free export is still on its way")
        PlanGate.delivery.hold(false)
        let finished = await PlanRouter.finished(started, session: PlanExport.session)
        require(note?.contains("http://127.0.0.1/plan-check/skycut/pro") == true && finished?["watermark"]?.stringValue == note,
                "the finished job says the watermark it was started with, not one from the later Pro licence: "
                    + "\(note ?? "none") / \(finished?["watermark"]?.stringValue ?? "none")")
    }
}

/// One preset's cases: where they write, which projects they export, the two timelines.
struct Place {
    let root: URL
    let preset: String
    let pictures: VideoEditProject
    let voice: VideoEditProject
    let states: States
}

struct States {
    let video: TimelineState
    let sound: TimelineState
}

/// What the export cases share: one AI session (it owns the projects after its first export), arguments, the account's
/// states, the outcome of one export.
@MainActor enum PlanExport {
    static let session = "plan-export"

    static func arguments(_ root: URL, _ name: String, _ preset: String, _ project: VideoEditProject) -> [String: JSONValue] {
        ["project": .string(project.shortID), "path": .string(root.appendingPathComponent(name + ".mp4").path),
         "preset": .string(preset), "encoder": "software"]
    }

    /// The account settled on `answer`, nothing on its way (no answer here runs out, so no ask starts in the background).
    static func settle(_ answer: PlanSkyStudio.Answer) async {
        _ = await PlanRouter.until(seconds: 5) { !SkyStudioAccount.shared.checking }
        PlanSkyStudio.hold(false)
        PlanSkyStudio.answer = answer
        await SkyStudioAccount.shared.refresh()
    }

    /// The account being checked until the returned ask is released (`release`): Sky Studio holds /me (then answers `answer`).
    static func checking(_ answer: PlanSkyStudio.Answer = .me(plan: "pro", watermark: false)) async -> Task<Void, Never> {
        _ = await PlanRouter.until(seconds: 5) { !SkyStudioAccount.shared.checking }
        PlanSkyStudio.answer = answer
        PlanSkyStudio.hold(true)
        let asked = PlanSkyStudio.meAsked
        let ask = Task { @MainActor in await SkyStudioAccount.shared.refresh() }
        _ = await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > asked }
        return ask
    }

    static func release(_ ask: Task<Void, Never>) async {
        PlanSkyStudio.hold(false)
        await ask.value
    }

    /// The delivered file of a finished export (get_job's answer) and what it is: a picture with or without the logo, or sound.
    struct Outcome {
        let status: String?
        let watermark: String?
        let path: String?
        let hasVideo: Bool
        let logo: Int?
    }

    static func outcome(_ finished: JSONValue?) async -> Outcome {
        let path = finished?["path"]?.stringValue
        let url = path.map { URL(fileURLWithPath: $0) }
        var hasVideo = false
        var logo: Int?
        if let url, FileManager.default.fileExists(atPath: url.path) {
            hasVideo = await PlanPixels.hasVideo(url)
            if hasVideo { logo = await PlanPixels.logo(url) }
        }
        return Outcome(status: finished?["status"]?.stringValue, watermark: finished?["watermark"]?.stringValue, path: path,
                       hasVideo: hasVideo, logo: logo)
    }
}

/// The watermark in a delivered file's pixels: the export-profile source is a solid blue clip, so the logo (white at 70 %) is the
/// only thing with red and green above 100. Read at 1.8 s, after the check's shape has gone.
enum PlanPixels {
    static func logo(_ url: URL) async -> Int? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        guard let image = try? await generator.image(at: CMTime(seconds: 1.8, preferredTimescale: 600)).image else { return nil }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 100 && pixels[$0 + 1] > 100 }.count
    }

    static func hasVideo(_ url: URL) async -> Bool {
        !((try? await AVURLAsset(url: url).loadTracks(withMediaType: .video)) ?? []).isEmpty
    }
}

/// Holds a step of an export on another thread until released: the file before it is delivered (ExportDelivery
/// .beforeMoveForChecks, on the delivery queue), or the destination's first look at the drive (ExportDestinationProbe, off the main
/// thread), so the licence or the account can change meanwhile.
final class PlanGate: @unchecked Sendable {
    static let delivery = PlanGate()
    static let destination = PlanGate()
    private let lock = NSLock()
    private var held = false

    func hold(_ value: Bool) { lock.withLock { held = value } }

    /// Off the main thread: waits (at most 30 s) until released.
    func waitWhileHeld() {
        let deadline = Date().addingTimeInterval(30)
        while lock.withLock({ held }), Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    }
}
