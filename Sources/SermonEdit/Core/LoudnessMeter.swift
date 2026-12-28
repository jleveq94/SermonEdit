import AVFoundation

/// Integrated loudness (LUFS) per ITU-R BS.1770-4 / EBU R128, used to make
/// every sermon come out at the same volume as other YouTube videos.
final class LoudnessMeter {
    private struct Biquad {
        var b0, b1, b2, a1, a2: Double
        var z1 = 0.0, z2 = 0.0

        mutating func process(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    let sampleRate: Double
    private var shelf: [Biquad]
    private var highpass: [Biquad]
    private let subBlockLength: Int          // 100 ms
    private var subBlockFill = 0
    private var subBlockEnergy = [Double]()  // per channel, current sub-block
    private var recentSubBlocks: [Double] = []  // summed (over channels) mean-square per 100 ms
    private var shortTermSubBlocks: [Double] = []  // last 3 s of sub-blocks
    private(set) var blockPowers: [Double] = [] // 400 ms blocks, 75 % overlap
    private(set) var samplePeak: Double = 0

    init(sampleRate: Double, channels: Int = 2) {
        self.sampleRate = sampleRate
        let fs = sampleRate

        // K-weighting filters, computed for any sample rate (same method as
        // libebur128; reproduces the BS.1770 coefficients exactly at 48 kHz).
        // Stage 1: high shelf (head effects)
        do {
            let f0 = 1681.974450955533, gainDB = 3.999843853973347, q = 0.7071752369554196
            let k = tan(Double.pi * f0 / fs)
            let vh = pow(10, gainDB / 20)
            let vb = pow(vh, 0.4996667741545416)
            let a0 = 1 + k / q + k * k
            let f = Biquad(b0: (vh + vb * k / q + k * k) / a0,
                           b1: 2 * (k * k - vh) / a0,
                           b2: (vh - vb * k / q + k * k) / a0,
                           a1: 2 * (k * k - 1) / a0,
                           a2: (1 - k / q + k * k) / a0)
            shelf = Array(repeating: f, count: channels)
        }
        // Stage 2: high pass (RLB)
        do {
            let f0 = 38.13547087602444, q = 0.5003270373238773
            let k = tan(Double.pi * f0 / fs)
            let d = 1 + k / q + k * k
            let f = Biquad(b0: 1, b1: -2, b2: 1, a1: 2 * (k * k - 1) / d, a2: (1 - k / q + k * k) / d)
            highpass = Array(repeating: f, count: channels)
        }
        subBlockLength = max(1, Int((sampleRate * 0.1).rounded()))
        subBlockEnergy = Array(repeating: 0, count: channels)
    }

    /// Feed non-interleaved channel data.
    func process(channels data: [UnsafePointer<Float>], frameCount: Int) {
        let chCount = min(data.count, shelf.count)
        guard chCount > 0 else { return }
        for i in 0..<frameCount {
            for c in 0..<chCount {
                let x = Double(data[c][i])
                let ax = abs(x)
                if ax > samplePeak { samplePeak = ax }
                let y = highpass[c].process(shelf[c].process(x))
                subBlockEnergy[c] += y * y
            }
            subBlockFill += 1
            if subBlockFill == subBlockLength { finishSubBlock(channelCount: chCount) }
        }
    }

    /// Convenience for tests and simple callers.
    func process(_ channels: [[Float]]) {
        let n = channels.map(\.count).min() ?? 0
        var ptrs: [UnsafePointer<Float>] = []
        var holders: [UnsafeMutablePointer<Float>] = []
        for ch in channels {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: max(n, 1))
            ch.withUnsafeBufferPointer { src in p.initialize(from: src.baseAddress!, count: n) }
            holders.append(p)
            ptrs.append(UnsafePointer(p))
        }
        process(channels: ptrs, frameCount: n)
        holders.forEach { $0.deallocate() }
    }

    private func finishSubBlock(channelCount: Int) {
        var sum = 0.0
        for c in 0..<channelCount {
            sum += subBlockEnergy[c] / Double(subBlockLength)   // channel weight G = 1 for L/R
            subBlockEnergy[c] = 0
        }
        subBlockFill = 0
        recentSubBlocks.append(sum)
        if recentSubBlocks.count > 4 { recentSubBlocks.removeFirst() }
        shortTermSubBlocks.append(sum)
        if shortTermSubBlocks.count > 30 { shortTermSubBlocks.removeFirst() }
        if recentSubBlocks.count == 4 {
            blockPowers.append(recentSubBlocks.reduce(0, +) / 4)
        }
    }

    private static func lufs(_ power: Double) -> Double { -0.691 + 10 * log10(max(power, 1e-20)) }

    /// Gated integrated loudness, or nil when the audio is (near) silent.
    var integratedLoudness: Double? {
        let absGated = blockPowers.filter { Self.lufs($0) > -70 }
        guard !absGated.isEmpty else { return nil }
        let relThreshold = Self.lufs(absGated.reduce(0, +) / Double(absGated.count)) - 10
        let relGated = absGated.filter { Self.lufs($0) > relThreshold }
        guard !relGated.isEmpty else { return nil }
        return Self.lufs(relGated.reduce(0, +) / Double(relGated.count))
    }

    var samplePeakDB: Double { 20 * log10(max(samplePeak, 1e-12)) }

    /// Loudness of the last 3 seconds (EBU "short-term"), or nil until 3 s were heard.
    var shortTermLoudness: Double? {
        guard shortTermSubBlocks.count == 30 else { return nil }
        return Self.lufs(shortTermSubBlocks.reduce(0, +) / 30)
    }

    /// Seconds of audio that count towards the integrated loudness (louder than
    /// the -70 LUFS silence gate).
    var measuredSeconds: Double {
        Double(blockPowers.filter { Self.lufs($0) > -70 }.count) * 0.1
    }
}

/// Live loudness of what the preview is playing, for the Limiter's guide.
/// Fed from an audio tap, read by the UI.
final class LiveLoudness: @unchecked Sendable {
    struct Reading {
        var shortTerm: Double?      // LUFS, last 3 s
        var integrated: Double?     // LUFS, since playback started
        var seconds: Double         // how much speech the average is based on
    }

    private let lock = NSLock()
    private var meter: LoudnessMeter?
    private var cached = Reading(shortTerm: nil, integrated: nil, seconds: 0)
    private var cachedAt = Date.distantPast

    /// Starts a fresh measurement (each time playback starts, or after a change).
    func reset() {
        lock.lock()
        meter = nil
        cached = Reading(shortTerm: nil, integrated: nil, seconds: 0)
        cachedAt = .distantPast
        lock.unlock()
    }

    func ingest(_ buffer: AVAudioPCMBuffer) {
        guard let ch = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let count = Int(buffer.format.channelCount)
        let channels = count > 1 ? [UnsafePointer(ch[0]), UnsafePointer(ch[1])] : [UnsafePointer(ch[0]), UnsafePointer(ch[0])]
        lock.lock()
        if meter == nil || meter!.sampleRate != buffer.format.sampleRate {
            meter = LoudnessMeter(sampleRate: buffer.format.sampleRate)
        }
        meter!.process(channels: channels, frameCount: Int(buffer.frameLength))
        lock.unlock()
    }

    func read() -> Reading {
        lock.lock(); defer { lock.unlock() }
        guard let meter else { return cached }
        let now = Date()
        // The integrated value scans every block so far; refresh it twice a second.
        if now.timeIntervalSince(cachedAt) > 0.5 {
            cached.integrated = meter.integratedLoudness
            cached.seconds = meter.measuredSeconds
            cachedAt = now
        }
        cached.shortTerm = meter.shortTermLoudness
        return cached
    }
}
