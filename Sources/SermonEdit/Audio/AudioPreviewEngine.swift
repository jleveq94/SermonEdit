import AVFoundation

/// Plays the sermon audio through the full effect chain (built-ins + plugins)
/// in real time while the video plays, so every change is heard immediately.
final class AudioPreviewEngine {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    let builtIns = BuiltInEffects()
    private let outputGain = AVAudioUnitEQ(numberOfBands: 1)  // band stays bypassed; used for globalGain only
    private let limiter = BuiltInEffects.makeLimiter()
    private var plugins: [AVAudioUnit] = []

    private let feedQueue = DispatchQueue(label: "SermonEdit.audioFeed", qos: .userInteractive)
    private var reader: AudioSourceReader?
    private var generation = 0
    private var nextPosition: AVAudioFramePosition = 0
    private var startSeconds: Double = 0
    private var buffersInFlight = 0
    private let chunkFrames: AVAudioFrameCount = 8192
    private let maxInFlight = 6

    private(set) var isPlaying = false
    var sampleRate: Double { reader?.sampleRate ?? 48_000 }
    var hasAudio: Bool { reader != nil }

    init() {
        engine.attach(player)
        builtIns.nodes.forEach { engine.attach($0) }
        engine.attach(outputGain)
        engine.attach(limiter)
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
        let chain: [AVAudioNode] = [player] + builtIns.nodes + plugins + [outputGain, limiter]
        for node in chain { engine.disconnectNodeOutput(node) }
        for (a, b) in zip(chain, chain.dropFirst()) {
            engine.connect(a, to: b, format: format)
        }
        engine.connect(limiter, to: engine.mainMixerNode, format: format)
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
            nextPosition = AVAudioFramePosition(startSeconds * reader.sampleRate)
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
