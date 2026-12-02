import AVFoundation

/// Pull-based source of stereo float audio for offline rendering.
protocol AudioFrameProvider: AnyObject {
    var totalFrames: AVAudioFramePosition { get }
    func next(maxFrames: AVAudioFrameCount) throws -> AVAudioPCMBuffer?
}

/// Reads only the kept parts of the sermon, back to back, with tiny fades at
/// each edit so cuts never click.
final class SegmentProvider: AudioFrameProvider {
    private let reader: AudioSourceReader
    private let spans: [(start: AVAudioFramePosition, end: AVAudioFramePosition)]
    private var index = 0
    private var offset: AVAudioFramePosition = 0
    private let fadeFrames: AVAudioFramePosition
    let totalFrames: AVAudioFramePosition

    init(reader: AudioSourceReader, timeMap: TimeMap) {
        self.reader = reader
        let sr = reader.sampleRate
        spans = timeMap.segments.map {
            let s = AVAudioFramePosition(($0.sourceStart * sr).rounded())
            let e = min(reader.length, AVAudioFramePosition(($0.sourceEnd * sr).rounded()))
            return (s, max(s, e))
        }
        totalFrames = spans.reduce(0) { $0 + ($1.end - $1.start) }
        fadeFrames = AVAudioFramePosition(sr * 0.006)
    }

    func next(maxFrames: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        while index < spans.count {
            let span = spans[index]
            let remaining = span.end - span.start - offset
            if remaining <= 0 { index += 1; offset = 0; continue }
            let n = AVAudioFrameCount(min(AVAudioFramePosition(maxFrames), remaining))
            guard let buf = try reader.read(at: span.start + offset, frames: n) else {
                index += 1; offset = 0; continue
            }
            applyFades(buf, segmentIndex: index, offsetInSegment: offset, segmentLength: span.end - span.start)
            offset += AVAudioFramePosition(buf.frameLength)
            return buf
        }
        return nil
    }

    private func applyFades(_ buf: AVAudioPCMBuffer, segmentIndex: Int, offsetInSegment: AVAudioFramePosition, segmentLength: AVAudioFramePosition) {
        guard let ch = buf.floatChannelData, fadeFrames > 0 else { return }
        let fadeIn = segmentIndex > 0
        let fadeOut = segmentIndex < spans.count - 1
        guard fadeIn || fadeOut else { return }
        for i in 0..<Int(buf.frameLength) {
            let pos = offsetInSegment + AVAudioFramePosition(i)
            var g: Float = 1
            if fadeIn && pos < fadeFrames { g = min(g, Float(pos) / Float(fadeFrames)) }
            let fromEnd = segmentLength - 1 - pos
            if fadeOut && fromEnd < fadeFrames { g = min(g, Float(max(fromEnd, 0)) / Float(fadeFrames)) }
            if g < 1 {
                ch[0][i] *= g
                ch[1][i] *= g
            }
        }
    }
}

/// Reads a rendered float file, applying a gain.
final class FileProvider: AudioFrameProvider {
    private let file: AVAudioFile
    private let gain: Float
    let totalFrames: AVAudioFramePosition

    init(url: URL, gain: Float) throws {
        file = try AVAudioFile(forReading: url)
        totalFrames = file.length
        self.gain = gain
    }

    func next(maxFrames: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        guard file.framePosition < file.length else { return nil }
        let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: maxFrames)!
        try file.read(into: buf, frameCount: maxFrames)
        guard buf.frameLength > 0 else { return nil }
        buf.scale(by: gain)
        return buf
    }
}

enum OfflineAudioRenderer {
    static let maxFrames: AVAudioFrameCount = 4096

    /// Runs `provider` through `effects` faster than real time and hands each
    /// rendered block to `sink`. Plugin latency is compensated so audio stays in
    /// sync with the picture.
    static func render(provider: AudioFrameProvider,
                       effects: [AVAudioNode],
                       sampleRate: Double,
                       cancel: CancelFlag,
                       progress: (Double) -> Void,
                       sink: (AVAudioPCMBuffer) throws -> Void) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maxFrames)
        let player = AVAudioPlayerNode()
        engine.attach(player)
        effects.forEach { engine.attach($0) }
        let chain: [AVAudioNode] = [player] + effects
        for (a, b) in zip(chain, chain.dropFirst()) { engine.connect(a, to: b, format: format) }
        engine.connect(chain.last!, to: engine.mainMixerNode, format: format)
        engine.prepare()
        try engine.start()
        player.play()
        defer {
            player.stop()
            engine.stop()
            effects.forEach { engine.detach($0) }
        }

        let latencySeconds = effects.compactMap { ($0 as? AVAudioUnit)?.auAudioUnit.latency }.reduce(0, +)
        let latencyFrames = AVAudioFramePosition((latencySeconds * sampleRate).rounded())
        let total = provider.totalFrames
        let totalOut = total + latencyFrames

        let out = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: maxFrames)!
        var scheduled: AVAudioFramePosition = 0
        var rendered: AVAudioFramePosition = 0
        var lastReport = 0.0

        while rendered < totalOut {
            if cancel.isCancelled { throw CancellationError() }
            while scheduled < rendered + AVAudioFramePosition(maxFrames) * 3 {
                if let buf = try provider.next(maxFrames: maxFrames) {
                    player.scheduleBuffer(buf, completionHandler: nil)
                    scheduled += AVAudioFramePosition(buf.frameLength)
                } else {
                    player.scheduleBuffer(.silence(format: format, frames: maxFrames), completionHandler: nil)
                    scheduled += AVAudioFramePosition(maxFrames)
                }
            }
            let n = AVAudioFrameCount(min(AVAudioFramePosition(maxFrames), totalOut - rendered))
            let status = try engine.renderOffline(n, to: out)
            switch status {
            case .success:
                let got = AVAudioFramePosition(out.frameLength)
                // Drop the plugin-latency frames at the start.
                let skip = max(0, min(got, latencyFrames - rendered))
                let keep = got - skip
                if keep > 0 {
                    try sink(skip == 0 ? out.slice(from: 0, count: AVAudioFrameCount(keep))
                                       : out.slice(from: AVAudioFrameCount(skip), count: AVAudioFrameCount(keep)))
                }
                rendered += got
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                continue
            case .error:
                throw NSError(domain: "SermonEdit", code: 20, userInfo: [NSLocalizedDescriptionKey: "Audio processing failed."])
            @unknown default:
                throw NSError(domain: "SermonEdit", code: 21, userInfo: [NSLocalizedDescriptionKey: "Audio processing failed."])
            }
            let p = Double(rendered) / Double(max(totalOut, 1))
            if p - lastReport > 0.005 { lastReport = p; progress(p) }
        }
        progress(1)
    }
}

/// Thread-safe cancel flag shared by export steps.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}
