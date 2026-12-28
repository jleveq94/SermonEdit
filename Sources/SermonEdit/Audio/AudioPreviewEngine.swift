import AVFoundation

/// Plays the sermon audio through the full effect chain (built-ins + plugins)
/// in real time while the video plays, so every change is heard immediately.
final class AudioPreviewEngine {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    let builtIns = BuiltInEffects()
    /// Listening volume only: after the final limiter, so it never changes the export.
    private let outputGain = AVAudioUnitEQ(numberOfBands: 1)  // band stays bypassed; used for globalGain only
    /// Protects your ears/speakers when the listening volume is turned up.
    private let safetyLimiter = BuiltInEffects.makeLimiter()
    private var plugins: [AVAudioUnit] = []

    private let feedQueue = DispatchQueue(label: "SermonEdit.audioFeed", qos: .userInteractive)
    private var reader: AudioSourceReader?
    private var generation = 0
    private var nextPosition: AVAudioFramePosition = 0
    private var startSeconds: Double = 0
    private var buffersInFlight = 0
    private let chunkFrames: AVAudioFrameCount = 8192
    private let maxInFlight = 6

    /// Output levels for the on-screen meters (the export level: after the
    /// final limiter, before the listening volume).
    let meter = LevelMeter()
    /// Loudness of the final output, for the Limiter's guide.
    let loudness = LiveLoudness()
    private let reduction = GainReductionMeter()
    /// How far ahead audio is fed so that, after the effects' own delay, it
    /// lines up with the picture.
    private var lead: Double = 0

    private(set) var isPlaying = false
    var sampleRate: Double { reader?.sampleRate ?? 48_000 }
    var hasAudio: Bool { reader != nil }

    init() {
        engine.attach(player)
        builtIns.nodes.forEach { engine.attach($0) }
        engine.attach(builtIns.limiter)
        engine.attach(outputGain)
        engine.attach(safetyLimiter)
    }

    /// How hard the final limiter is working right now (dB of gain reduction, held briefly).
    func readGainReduction() -> Double {
        reduction.read(newest: Double(builtIns.limiterKernel?.takeGainReduction() ?? 0))
    }

    /// Total delay of the effects (ours report theirs; plugins report theirs).
    private var processingLatency: Double {
        let units = (builtIns.nodes + plugins + [builtIns.limiter]).compactMap { $0 as? AVAudioUnit }
        return units.reduce(0) { $0 + max(0, $1.auAudioUnit.latency) }
    }

    func load(url: URL, channelMode: ChannelMode) throws {
        stop()
        let r = try AudioSourceReader(url: url, channelMode: channelMode)
        feedQueue.sync { reader = r }
        try rebuildGraph(plugins: plugins)
    }

    func setChannelMode(_ mode: ChannelMode) {
        feedQueue.sync { reader?.channelMode = mode }
    }

    func apply(_ s: AudioSettings) {
        builtIns.apply(s)
        outputGain.globalGain = Float(min(max(s.previewGain, -24), 24))
        if reader?.channelMode != s.channelMode { setChannelMode(s.channelMode) }
    }

    /// Re-wires the chain. Plugin instances must not be attached to any other engine.
    func rebuildGraph(plugins newPlugins: [AVAudioUnit]) throws {
        let wasPlaying = isPlaying
        let resumeAt = currentTime ?? startSeconds
        stop()
        engine.stop()

        for p in plugins where !newPlugins.contains(where: { $0 === p }) {
            engine.detach(p)
        }
        for p in newPlugins where p.engine == nil {
            engine.attach(p)
        }
        plugins = newPlugins

        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let chain: [AVAudioNode] = [player] + builtIns.nodes + plugins + [builtIns.limiter, outputGain, safetyLimiter]
        for node in chain { engine.disconnectNodeOutput(node) }
        for (a, b) in zip(chain, chain.dropFirst()) {
            engine.connect(a, to: b, format: format)
        }
        engine.connect(safetyLimiter, to: engine.mainMixerNode, format: format)
        // Meters read the final limiter's output: exactly what will be exported.
        builtIns.limiter.removeTap(onBus: 0)
        let meter = self.meter, loudness = self.loudness
        builtIns.limiter.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            meter.ingest(buffer)
            loudness.ingest(buffer)
        }
        engine.prepare()
        try engine.start()
        if wasPlaying { play(from: resumeAt) }
    }

    // MARK: Transport

    /// Starts playback at `seconds` (source time). With `hostTime`, playback
    /// starts exactly at that host clock instant (used to line up with video).
    func play(from seconds: Double, atHostTime hostTime: UInt64? = nil) {
        feedQueue.sync {
            guard let reader else { return }
            generation += 1
            player.stop()
            buffersInFlight = 0
            startSeconds = max(0, seconds)
            lead = min(processingLatency, 0.5)
            nextPosition = AVAudioFramePosition((startSeconds + lead) * reader.sampleRate)
            fillLocked(generation: generation)
        }
        if !engine.isRunning { try? engine.start() }
        player.play(at: hostTime.map { AVAudioTime(hostTime: $0) })
        isPlaying = true
    }

    func stop() {
        feedQueue.sync {
            generation += 1
            player.stop()
            buffersInFlight = 0
        }
        isPlaying = false
    }

    /// Current playback position in source seconds (nil when not playing).
    var currentTime: Double? {
        guard isPlaying,
              let nodeTime = player.lastRenderTime,
              let playerTime = player.playerTime(forNodeTime: nodeTime) else { return nil }
        return startSeconds + Double(playerTime.sampleTime) / playerTime.sampleRate
    }

    private func fillLocked(generation gen: Int) {
        guard let reader else { return }
        while buffersInFlight < maxInFlight {
            guard let buffer = try? reader.read(at: nextPosition, frames: chunkFrames) else { return }
            nextPosition += AVAudioFramePosition(buffer.frameLength)
            buffersInFlight += 1
            player.scheduleBuffer(buffer, completionCallbackType: .dataConsumed) { [weak self] _ in
                guard let self else { return }
                self.feedQueue.async {
                    guard gen == self.generation else { return }
                    self.buffersInFlight -= 1
                    self.fillLocked(generation: gen)
                }
            }
        }
    }

    func shutdown() {
        stop()
        engine.stop()
    }
}

/// Holds the limiter's gain reduction for a moment so short peaks stay readable.
final class GainReductionMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var shown = 0.0
    private var lastRead = Date()

    func read(newest: Double) -> Double {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        let dt = now.timeIntervalSince(lastRead)
        lastRead = now
        shown = max(newest, shown - 6 * dt)      // falls back at 6 dB/s
        return max(0, shown)
    }
}

/// Thread-safe peak meter with standard ballistics (instant attack, ~20 dB/s fall,
/// 1.5 s peak hold). Written from the audio thread, read by the UI.
final class LevelMeter: @unchecked Sendable {
    struct Reading {
        var level: (Double, Double)   // dBFS
        var peak: (Double, Double)    // held peak, dBFS
    }

    static let floor = -60.0
    private let lock = NSLock()
    private var incoming: (Float, Float) = (0, 0)
    private var shown: (Double, Double) = (floor, floor)
    private var held: (Double, Double) = (floor, floor)
    private var heldAt: (Date, Date) = (.distantPast, .distantPast)
    private var lastRead = Date()

    func ingest(_ buffer: AVAudioPCMBuffer) {
        guard let ch = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength)
        let count = Int(buffer.format.channelCount)
        var peaks: [Float] = [0, 0]
        for c in 0..<min(count, 2) {
            var p: Float = 0
            let d = ch[c]
            for i in 0..<n { p = max(p, abs(d[i])) }
            peaks[c] = p
        }
        if count == 1 { peaks[1] = peaks[0] }
        lock.lock()
        incoming = (max(incoming.0, peaks[0]), max(incoming.1, peaks[1]))
        lock.unlock()
    }

    func read() -> Reading {
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        let dt = now.timeIntervalSince(lastRead)
        lastRead = now
        func db(_ v: Float) -> Double { v > 0 ? max(Self.floor, 20 * log10(Double(v))) : Self.floor }
        let fall = 20.0 * dt
        let new = (db(incoming.0), db(incoming.1))
        incoming = (0, 0)
        shown.0 = max(new.0, shown.0 - fall)
        shown.1 = max(new.1, shown.1 - fall)
        if shown.0 >= held.0 || now.timeIntervalSince(heldAt.0) > 1.5 { held.0 = shown.0; heldAt.0 = now }
        if shown.1 >= held.1 || now.timeIntervalSince(heldAt.1) > 1.5 { held.1 = shown.1; heldAt.1 = now }
        return Reading(level: shown, peak: held)
    }
}
