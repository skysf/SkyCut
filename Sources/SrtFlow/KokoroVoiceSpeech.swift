import Foundation
import SrtFlowKokoro

// MARK: - 用本机的 Kokoro 读一句旁白
//
// 管什么：模型只在 NeuralWork 的那一条 voice 队列上加载、推理（CoreML 的推理卡线程，不进协作线程池；模型不同时跑两次）；
// 一句旁白放得下就整句读（KokoroVoicePieces），token 超了或者声音超 5 秒就切成两半，每一段怎么读在 KokoroPieceReader
// （太短的垫一句、炸了换一句），一段段读完按字的时刻裁好拼起来
// （KokoroVoiceAssembly），过一道音量存成 .m4a（AIAudioFileWriter），词的时间走和 macOS 配音同一条路（AIVoiceWords）。
// 闲置两分钟卸掉模型（它常驻 300 多 MB）。
// 不管什么：模型下没下、在哪（KokoroVoicePack）、挑哪个音色（AIVoiceChoice）。
// Since 2026-12-19 (Neural Engine plan 7.5) a line is one NeuralWork attempt of kind voice: load, renders and unload all run on
// NeuralWork's one serial voice queue (so the box still needs no lock), within a 60 s budget; past it the line fails with a
// retryable error and nothing lands. The model loads with `.cpuAndGPU` (N1: as fast as `.all` on this M1, and it answered while
// a request waited on the busy compile service; docs/reports/2026-12-19-neural-engine-probes.md). Removing the pack bumps the
// box's generation, so a load that finishes after it is dropped, never used.

@MainActor
final class KokoroVoiceSpeech {
    static let shared = KokoroVoiceSpeech()

    /// 闲置多久卸掉模型。
    static let idleUnload: Duration = .seconds(120)

    private let box = KokoroEngineBox()
    private var unloadTask: Task<Void, Never>?

    private init() {}

    /// 装好的模型里有哪些音色（看 voices 文件夹，不用加载模型）。
    nonisolated static func voiceNames(in directory: URL) -> [String] {
        let folder = directory.appendingPathComponent("voices", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    func speak(_ text: String, language: String, voice: String, speed: Double, to url: URL) async throws -> AISpeechSynthesis.Output {
        guard KokoroVoicePack.shared.isInstalled else {
            throw AIToolError("SkyCut's voices are not downloaded yet. Call add_voiceover with download_voices=true first.")
        }
        unloadTask?.cancel()
        let directory = KokoroVoicePack.directory
        let box = self.box
        let generation = box.generation
        let rendered = await NeuralWork.shared.run(.voice, within: NeuralBudget.voiceLine) {
            try box.withEngine(loadingFrom: directory, generation: generation) { engine in
                try Self.render(text, language: language, voice: voice, speed: speed, engine: engine)
            }
        }
        scheduleUnload()
        let raw: [Float], markers: [AIVoiceWords.Marker]
        switch rendered {
        case .success(let line): (raw, markers) = (line.samples, line.markers)
        case .failure(.failed(let failure)): throw failure.error
        case .failure(let miss):
            throw AIToolError("SkyCut's own voice didn't answer this time (\(miss.why)); nothing was added. Try again in a minute.",
                              details: ["status": "voice_busy", "retryable": true])
        }
        // Only a line read within its deadline gets here (NeuralWork), and only one still wanted is written.
        try Task.checkCancellation()
        let rate = Double(KokoroEngine.sampleRate)
        let samples = try AIAudioFileWriter.writeVoiceover(raw, sampleRate: rate, to: url)
        let words = AIVoiceWords.words(text: text, markers: markers, samples: samples, sampleRate: rate)
        return AISpeechSynthesis.Output(url: url, duration: Double(samples.count) / rate, words: words)
    }

    /// 删模型之前先把它从内存里放掉。The generation moves at once (a load still running is dropped when it ends); the engine is
    /// let go on the voice queue, after any line in flight.
    func unload() {
        unloadTask?.cancel()
        let box = self.box
        box.retire()
        NeuralWork.shared.voice.async { box.unload() }
    }

    private func scheduleUnload() {
        unloadTask?.cancel()
        unloadTask = Task { [weak self] in
            try? await Task.sleep(for: Self.idleUnload)
            guard !Task.isCancelled else { return }
            self?.unload()
        }
    }

    /// 在模型那条队列上读一句，语速按时长对准（`KokoroSpeedCalibration`）：模型的 speed 按 25 毫秒一格取整、停顿也不跟着变，
    /// 直接把要的 speed 给它常常只慢一点点。不是 1 倍时先按 1 倍读一遍量出时长，再按「1 倍的时长 ÷ speed」调给模型的 speed，
    /// 最多再读四次，留最接近的那一次。
    nonisolated private static func render(_ text: String, language: String, voice: String, speed: Double,
                                           engine: KokoroEngine) throws -> KokoroLine {
        let (samples, markers) = try calibrated(text, language: language, voice: voice, speed: speed, engine: engine)
        return KokoroLine(samples: samples, markers: markers)
    }

    nonisolated private static func calibrated(_ text: String, language: String, voice: String, speed: Double,
                                               engine: KokoroEngine) throws -> ([Float], [AIVoiceWords.Marker]) {
        let normal = try renderOnce(text, language: language, voice: voice, speed: 1, engine: engine)
        guard abs(speed - 1) > 0.005 else { return normal }
        let target = Double(normal.0.count) / speed
        var tried: [(speed: Double, duration: Double)] = [(1, Double(normal.0.count))]
        var modelSpeed = speed
        var best: ([Float], [AIVoiceWords.Marker])?
        for _ in 0..<KokoroSpeedCalibration.attempts {
            let attempt = try renderOnce(text, language: language, voice: voice, speed: modelSpeed, engine: engine)
            let duration = Double(attempt.0.count)
            if best.map({ abs(Double($0.0.count) - target) > abs(duration - target) }) ?? true { best = attempt }
            if KokoroSpeedCalibration.isClose(duration, to: target) { break }
            tried.append((modelSpeed, duration))
            modelSpeed = KokoroSpeedCalibration.next(target: target, tried: tried)
        }
        return best ?? normal
    }

    /// 在模型那条队列上：整句读（放得下的话）、读不下再切成两半、拼起来。每一段怎么读（太短的垫一句、炸了换一句）
    /// 在 KokoroPieceReader。
    nonisolated private static func renderOnce(_ text: String, language: String, voice: String, speed: Double,
                                               engine: KokoroEngine) throws -> ([Float], [AIVoiceWords.Marker]) {
        var pending = KokoroVoicePieces.whole(text)
        var spoken: [KokoroVoiceAssembly.SpokenPiece] = []
        var rounds = 0
        while !pending.isEmpty {
            rounds += 1
            guard rounds < 1_000 else { throw AIToolError("This line could not be split into parts SkyCut's voice can read.") }
            let piece = pending.removeFirst()
            switch try KokoroPieceReader.read(piece, of: text, language: language, voice: voice, speed: Float(speed), engine: engine) {
            case .spoken(let read):
                spoken.append(read)
            case .empty:
                continue
            case .tooLong:
                if let parts = KokoroVoicePieces.split(piece, in: text) {
                    pending.insert(contentsOf: parts, at: 0)
                } else if case .spoken(let read) = try KokoroPieceReader.read(
                    piece, of: text, language: language, voice: voice, speed: Float(speed), engine: engine, force: true
                ) {
                    // 一个词就超了（极少见）：截断着读，截掉的那几个字不出字幕。
                    spoken.append(read)
                }
            }
        }
        let assembled = KokoroVoiceAssembly.assemble(spoken, sampleRate: KokoroEngine.sampleRate,
                                                     samplesPerFrame: KokoroEngine.samplesPerFrame)
        guard !assembled.samples.isEmpty else { throw AIToolError("There is nothing to say in this line.") }
        return assembled
    }
}

/// One rendered line: its samples and its words' markers.
struct KokoroLine: Sendable {
    let samples: [Float]
    let markers: [AIVoiceWords.Marker]
}

/// The engine is touched only on NeuralWork's serial voice queue (one thing at a time there), so it needs no lock; only the
/// generation, moved from the main actor when the pack is removed, has one.
private final class KokoroEngineBox: @unchecked Sendable {
    private var engine: KokoroEngine?
    private var loadedGeneration = 0
    private let lock = NSLock()
    private var current = 0

    var generation: Int { lock.withLock { current } }

    /// The pack is going away: whatever is loaded or loading now is not used again.
    func retire() { lock.withLock { current += 1 } }

    func withEngine<T>(loadingFrom directory: URL, generation: Int, _ body: (KokoroEngine) throws -> T) throws -> T {
        if loadedGeneration != generation { engine = nil }
        if engine == nil {
            engine = try KokoroEngine.load(from: directory, computeUnits: .cpuAndGPU)
            loadedGeneration = generation
        }
        guard let engine, generation == self.generation else {
            throw AIToolError("SkyCut's voices were removed while this line was being read.")
        }
        return try body(engine)
    }

    func unload() { engine = nil }
}
