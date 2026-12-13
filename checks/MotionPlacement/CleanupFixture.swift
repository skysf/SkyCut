import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// Folders of synthetic films for the clean-up checks (docs/architecture/web-motion-renderer.md, section 17). A few small motions are rendered once
// by the real helper; every film folder gets copies of their files, so most cases render nothing. No project of this Mac is looked at: the
// finder's Spotlight is replaced by the files a case names.
@MainActor final class CleanupFilms {
    struct Motion {
        var record: WebMotionClipRecord
        var info: MediaInfo
        var movie: URL
        var fingerprint: String { record.provenance!.fingerprint }
        var bytes: Int64
        var seconds: Double
    }

    let root: URL
    private(set) var motions: [Motion] = []

    init(_ root: URL, motions count: Int) async throws {
        self.root = root
        let stock = root.appendingPathComponent("stock", isDirectory: true)
        for index in 0..<count {
            let record = WebMotionClipRecord(
                page: Self.page, parametersJSON: ##"{"text":"NUMBER \##(index)"}"##, name: "Motion \(index)", duration: 0.5, hitTime: 0.25,
                width: 320, height: 180, fps: 24)
            let rendered = try await WebMotionCache.render(record, directory: stock)
            motions.append(Motion(record: rendered.record, info: try await MediaProbe.probe(url: rendered.file, ffmpeg: nil).get(), movie: rendered.file,
                                  bytes: Self.size(rendered.file), seconds: rendered.result.timing.totalSeconds))
        }
    }

    static let page = MotionFixture.page.replacingOccurrences(of: "ctx.clearRect(0,0,canvas.width,canvas.height);",
                                                              with: "ctx.fillStyle='#204060';ctx.fillRect(0,0,canvas.width,canvas.height);")

    static func size(_ file: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.int64Value ?? 0 }

    // MARK: Films

    func folder(_ name: String) -> URL { root.appendingPathComponent(name, isDirectory: true) }
    static func motionFolder(_ film: URL) -> URL { film.appendingPathComponent("SkyCut/Motion", isDirectory: true) }

    /// A motion's files in a film's folder.
    @discardableResult
    func carry(_ index: Int, to film: URL) throws -> URL {
        let target = Self.motionFolder(film)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let name = motions[index].movie.deletingPathExtension().lastPathComponent
        for file in ["mov", "render.json", "html", "parameters.json"] {
            let to = target.appendingPathComponent("\(name).\(file)")
            if !FileManager.default.fileExists(atPath: to.path) {
                try FileManager.default.copyItem(at: motions[index].movie.deletingPathExtension().appendingPathExtension(file), to: to)
            }
        }
        return target.appendingPathComponent("\(name).mov")
    }

    /// An open background project `<folder>/<name>.skycut` showing these motions one after the other on V2.
    func film(_ name: String, in folder: String, motions indexes: [Int], plain: [URL] = []) throws -> VideoEditProject {
        let home = self.folder(folder)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        guard let project = OpenProjects.shared.newProject(savingAs: home.appendingPathComponent("\(name).skycut"), placement: .background) else {
            throw AIToolError(OpenProjects.shared.failure ?? "\(name) could not be made")
        }
        project.ownUndoManager.groupsByEvent = false
        var clips: [EditClip] = []
        for index in indexes { clips.append(clip(index, movie: try carry(index, to: home), at: Double(clips.count))) }
        project.applyDocumentRepair { state in
            state.mainMagnet = false
            state.frameRate = .fps24
            if !clips.isEmpty { state.overlayTracks = [EditLane(clips: clips)] }
            for url in plain { state.mainClips.append(EditClip(sourceURL: url, sourceDuration: 0.5)) }
        }
        project.ownUndoManager.removeAllActions()
        guard project.saveNow() else { throw AIToolError("\(name) was not saved") }
        return project
    }

    func clip(_ index: Int, movie: URL, at start: Double) -> EditClip {
        var clip = EditClip(sourceURL: movie, sourceDuration: motions[index].record.duration)
        (clip.webMotion, clip.info, clip.timelineStart) = (motions[index].record, motions[index].info, start)
        return clip
    }

    // MARK: What is there

    /// Which of the stock motions have their movie / their mark in a film's folder.
    func movies(_ film: URL) -> [Int] { motions.indices.filter { exists(Self.motionFolder(film).appendingPathComponent(motions[$0].movie.lastPathComponent)) } }
    func marks(_ film: URL) -> [Int] {
        motions.indices.filter { exists(WebMotionClipRecord.cleanMark(beside: Self.motionFolder(film).appendingPathComponent(motions[$0].movie.lastPathComponent))) }
    }
    private func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    /// Waits until nothing of the project's motions is looked up or rendered any more.
    func settle(_ project: VideoEditProject) async throws {
        let deadline = Date().addingTimeInterval(60)
        repeat { try await Task.sleep(for: .milliseconds(120)) } while Date() < deadline && !recoveryFinished(project)
        motionRequire(recoveryFinished(project), "the project's motions settle")
    }

    /// What every preview rebuild and app activation does.
    func revalidate(_ project: VideoEditProject) async throws {
        project.revalidateMediaLocations()
        try await settle(project)
    }

    func bytes(_ indexes: Int...) -> Int64 { indexes.reduce(0) { $0 + motions[$1].bytes } }
}

/// Counts real renders (each installs a movie).
final class RenderCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func start() { WebMotionCacheFiles.beforeInstallForChecks = { [self] _ in lock.withLock { count += 1 } } }
    func stop() { WebMotionCacheFiles.beforeInstallForChecks = nil }
}
