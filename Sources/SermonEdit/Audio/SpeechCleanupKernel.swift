import Accelerate
import AVFoundation

/// Noise reduction and room-echo removal for speech, in one pass.
///
/// Both work on the same short-time spectrum (2048-point frames, 75% overlap,
/// square-root Hann windows, so an untouched signal is rebuilt exactly):
///
/// * **Noise**: the background level in each frequency band is tracked
///   continuously with minimum statistics (Martin, 2001). The quietest level
///   seen over the last ~2 s is the noise, so it follows HVAC, hiss and hum on
///   its own, with no "learn noise" step.
/// * **Room echo**: the late reverberation heard now is estimated from what was
///   in each band ~50 ms ago, decayed by a typical sanctuary's reverb time
///   (Lebart et al., 2001).
///
/// The gain per band is a Wiener gain on a "decision-directed" signal-to-noise
/// estimate (Ephraim & Malah, 1984). That smoothing is what avoids the watery,
/// chirpy "musical noise" of simple spectral subtraction. The background is
/// turned down to a floor, never removed completely, so it stays natural.
/// The same gain is used for both channels, so the stereo image is kept.
///
/// Parameter 0: noise reduction 0…1. Parameter 1: de-reverb 0…1.
/// Both at 0 = original audio straight through, with no delay.
final class SpeechCleanupKernel: DSPKernel {
    static let n = 2048
    static let hop = 512
    private static let log2n = vDSP_Length(11)
    private static let half = n / 2
    private static let bins = half + 1

    // Minimum statistics: 8 sub-windows of ~0.25 s each = ~2 s of history.
    private static let subWindows = 8
    private static let biasCompensation: Float = 1.6
    private static let assumedReverbTime = 1.2      // seconds (RT60 of a typical sanctuary)

    private var noiseAmount: AUValue = 0
    private var reverbAmount: AUValue = 0
    private var setup: FFTSetup?
    private var channels = 0

    // Per-channel streaming buffers (up to 2 channels).
    private var ring: [UnsafeMutablePointer<Float>] = []     // last n input samples
    private var accum: [UnsafeMutablePointer<Float>] = []    // overlap-add accumulator
    private var ready: [UnsafeMutablePointer<Float>] = []    // hop samples ready to output
    private var realp: [UnsafeMutablePointer<Float>] = []
    private var imagp: [UnsafeMutablePointer<Float>] = []

    // Spectral state (bins each, unless noted).
    private var window: UnsafeMutablePointer<Float>?         // n
    private var frame: UnsafeMutablePointer<Float>?          // n
    private var power: UnsafeMutablePointer<Float>?
    private var slowPower: UnsafeMutablePointer<Float>?      // for noise tracking
    private var fastPower: UnsafeMutablePointer<Float>?      // for reverb tracking
    private var subMin: UnsafeMutablePointer<Float>?
    private var minima: UnsafeMutablePointer<Float>?         // subWindows × bins
    private var noise: UnsafeMutablePointer<Float>?
    private var history: UnsafeMutablePointer<Float>?        // (delayFrames + 1) × bins
    private var previousClean: UnsafeMutablePointer<Float>?
    private var rawGain: UnsafeMutablePointer<Float>?
    private var gains: UnsafeMutablePointer<Float>?

    private var writePos = 0, readPos = 0, hopCount = 0
    private var started = false
    private var subLength = 1, subCount = 0, minimaIndex = 0
    private var delayFrames = 1, historyIndex = 0
    private var reverbDecay: Float = 0.5

    private static let unset: Float = 1e30

    override func setParameter(_ address: AUParameterAddress, _ value: AUValue) {
        let v = min(max(value, 0), 1)
        if address == 0 { noiseAmount = v } else if address == 1 { reverbAmount = v }
    }

    override func parameter(_ address: AUParameterAddress) -> AUValue {
        address == 0 ? noiseAmount : address == 1 ? reverbAmount : 0
    }

    private var isActive: Bool { noiseAmount > 0.0005 || reverbAmount > 0.0005 }

    override func prepare(format: AVAudioFormat, maxFrames: Int) throws {
        deallocate()
        let n = Self.n, half = Self.half, bins = Self.bins
        channels = min(Int(format.channelCount), 2)
        setup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))

        func buf(_ count: Int, _ value: Float = 0) -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: count)
            p.initialize(repeating: value, count: count)
            return p
        }
        for _ in 0..<channels {
            ring.append(buf(n)); accum.append(buf(n)); ready.append(buf(Self.hop))
            realp.append(buf(half)); imagp.append(buf(half))
        }
        let w = buf(n)
        for i in 0..<n { w[i] = sqrt(0.5 - 0.5 * cos(2 * Float.pi * Float(i) / Float(n))) }   // periodic √Hann
        window = w
        frame = buf(n)

        let hopSeconds = Double(Self.hop) / format.sampleRate
        subLength = max(1, Int((0.25 / hopSeconds).rounded()))
        delayFrames = max(1, Int((0.05 / hopSeconds).rounded()))                 // ~50 ms
        let delta = 3 * log(10.0) / Self.assumedReverbTime
        reverbDecay = Float(exp(-2 * delta * Double(delayFrames) * hopSeconds))

        power = buf(bins)
        slowPower = buf(bins)
        fastPower = buf(bins)
        subMin = buf(bins, Self.unset)
        minima = buf(Self.subWindows * bins, Self.unset)
        noise = buf(bins)
        history = buf((delayFrames + 1) * bins)
        previousClean = buf(bins)
        rawGain = buf(bins, 1)
        gains = buf(bins, 1)
        writePos = 0; readPos = 0; hopCount = 0
        started = false
        subCount = 0; minimaIndex = 0; historyIndex = 0
        latencySamples = isActive ? n : 0
    }

    override func deallocate() {
        for p in ring + accum + ready + realp + imagp { p.deallocate() }
        ring = []; accum = []; ready = []; realp = []; imagp = []
        for p in [window, frame, power, slowPower, fastPower, subMin, minima, noise, history, previousClean, rawGain, gains] {
            p?.deallocate()
        }
        window = nil; frame = nil; power = nil; slowPower = nil; fastPower = nil; subMin = nil
        minima = nil; noise = nil; history = nil; previousClean = nil; rawGain = nil; gains = nil
        if let setup { vDSP_destroy_fftsetup(setup) }
        setup = nil
    }

    override func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer,
                          frames: Int, timestamp: UnsafePointer<AudioTimeStamp>) {
        let ch = min(channels, input.count, output.count)
        guard ch > 0, setup != nil else { return }
        let inA = input[0].mData!.assumingMemoryBound(to: Float.self)
        let outA = output[0].mData!.assumingMemoryBound(to: Float.self)
        let inB = ch > 1 ? input[1].mData!.assumingMemoryBound(to: Float.self) : inA
        let outB = ch > 1 ? output[1].mData!.assumingMemoryBound(to: Float.self) : outA
        let mask = Self.n - 1

        // Off = straight through with no delay (keeps the preview in lip-sync).
        // The analysis keeps running, so the noise level is already known and
        // switching on is seamless.
        let active = isActive
        latencySamples = active ? Self.n : 0
        for i in 0..<frames {
            let a = inA[i], b = inB[i]               // read before writing (may be in-place)
            ring[0][writePos] = a
            outA[i] = active ? ready[0][readPos] : a
            if ch > 1 {
                ring[1][writePos] = b
                outB[i] = active ? ready[1][readPos] : b
            }
            writePos = (writePos + 1) & mask
            readPos += 1
            hopCount += 1
            if hopCount == Self.hop {
                hopCount = 0
                readPos = 0
                processFrame(channels: ch, active: active)
            }
        }
    }

    private func processFrame(channels ch: Int, active: Bool) {
        guard let setup, let window, let frame, let power, let gains else { return }
        let n = Self.n, half = Self.half, bins = Self.bins, mask = n - 1

        // Forward FFT of each channel.
        for c in 0..<ch {
            for k in 0..<n { frame[k] = ring[c][(writePos + k) & mask] * window[k] }
            var split = DSPSplitComplex(realp: realp[c], imagp: imagp[c])
            frame.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
            }
            vDSP_fft_zrip(setup, &split, 1, Self.log2n, FFTDirection(kFFTDirection_Forward))
        }

        // Power per band, averaged over the channels.
        for k in 0..<bins {
            var p: Float = 0
            for c in 0..<ch {
                let re: Float, im: Float
                if k == 0 { re = realp[c][0]; im = 0 } else if k == half { re = imagp[c][0]; im = 0 } else { re = realp[c][k]; im = imagp[c][k] }
                p += re * re + im * im
            }
            power[k] = p / Float(ch)
        }

        updateGains(active: active)

        // Apply, inverse FFT, overlap-add.
        let scale = 0.5 / Float(2 * n)        // vDSP round trip = 2n; √Hann² at 75% overlap sums to 2
        for c in 0..<ch {
            let re = realp[c], im = imagp[c]
            if active {
                re[0] *= gains[0]
                im[0] *= gains[half]
                for k in 1..<half { re[k] *= gains[k]; im[k] *= gains[k] }
            }
            var split = DSPSplitComplex(realp: re, imagp: im)
            vDSP_fft_zrip(setup, &split, 1, Self.log2n, FFTDirection(kFFTDirection_Inverse))
            frame.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(half))
            }
            let acc = accum[c]
            for k in 0..<n { acc[k] += frame[k] * window[k] * scale }
            let out = ready[c]
            for k in 0..<Self.hop { out[k] = acc[k] }
            memmove(acc, acc + Self.hop, (n - Self.hop) * MemoryLayout<Float>.size)
            for k in (n - Self.hop)..<n { acc[k] = 0 }
        }
    }

    private func updateGains(active: Bool) {
        guard let power, let slowPower, let fastPower, let subMin, let minima, let noise,
              let history, let previousClean, let rawGain, let gains else { return }
        let bins = Self.bins, subWindows = Self.subWindows

        if !started {
            for k in 0..<bins { slowPower[k] = power[k]; noise[k] = power[k] }
            started = true
        }

        // 1. Track the background noise: the minimum of the smoothed level.
        for k in 0..<bins {
            let p = power[k]
            slowPower[k] = 0.85 * slowPower[k] + 0.15 * p
            fastPower[k] = 0.5 * fastPower[k] + 0.5 * p
            subMin[k] = min(subMin[k], slowPower[k])
        }
        subCount += 1
        if subCount == subLength {
            (minima + minimaIndex * bins).update(from: subMin, count: bins)
            minimaIndex = (minimaIndex + 1) % subWindows
            subMin.update(repeating: Self.unset, count: bins)
            subCount = 0
        }
        for k in 0..<bins {
            var m = subMin[k]
            for u in 0..<subWindows { m = min(m, minima[u * bins + k]) }
            let target = Self.biasCompensation * m
            // Falls at once, rises gently, so it never jumps when a sub-window ends.
            noise[k] = target < noise[k] ? target : 0.97 * noise[k] + 0.03 * target
        }

        // 2. Room echo: the level ~50 ms ago. Read it before it is overwritten.
        let old = history + ((historyIndex + 1) % (delayFrames + 1)) * bins
        let slot = history + historyIndex * bins

        // 3. Gains.
        if active {
            let an = noiseAmount, ar = reverbAmount
            let noiseWeight: Float = an > 0.0005 ? 1 + 0.6 * an : 0
            let reverbWeight: Float = ar > 0.0005 ? (1 + 1.5 * ar) * reverbDecay : 0
            let noiseFloor = pow(10, -(3 + 21 * an) / 20)      // -3 dB … -24 dB
            let reverbFloor = pow(10, -(2 + 14 * ar) / 20)     // -2 dB … -16 dB
            for k in 0..<bins {
                let ln = noiseWeight * noise[k]
                let lr = reverbWeight * old[k]
                let interference = max(ln + lr, 1e-12)
                let posterior = power[k] / interference
                let prior = max(0.98 * previousClean[k] / interference + 0.02 * max(posterior - 1, 0), 1e-4)
                let wiener = prior / (1 + prior)
                // Turn the background down to a floor, never to silence.
                let floor = (ln * noiseFloor + lr * reverbFloor) / interference
                rawGain[k] = floor + (1 - floor) * wiener
            }
            // Light smoothing across frequency.
            gains[0] = rawGain[0]
            gains[bins - 1] = rawGain[bins - 1]
            for k in 1..<(bins - 1) { gains[k] = 0.25 * rawGain[k - 1] + 0.5 * rawGain[k] + 0.25 * rawGain[k + 1] }
            for k in 0..<bins { previousClean[k] = gains[k] * gains[k] * power[k] }
        } else {
            for k in 0..<bins { gains[k] = 1; previousClean[k] = power[k] }
        }

        // Store the full level, without taking the noise estimate off: in short
        // pauses the tracker can mistake the room's echo tail for noise, and
        // subtracting it would leave that echo untouched.
        for k in 0..<bins { slot[k] = fastPower[k] }
        historyIndex = (historyIndex + 1) % (delayFrames + 1)
    }
}
