import Accelerate
import AVFoundation

/// Removes room echo (late reverberation) from speech.
///
/// Method: statistical late-reverb suppression (Lebart et al., 2001). In a
/// room, the reverb you hear now is roughly what was said ~50 ms ago, decayed
/// by the room. Each frequency band's level 50 ms ago (decayed) is subtracted
/// from the current level, so direct speech stays and the lingering tail is
/// turned down. Short-time Fourier transform: 1024-point frames, 75% overlap,
/// square-root Hann windows (perfect reconstruction at zero amount).
final class DeReverbKernel: DSPKernel {
    static let n = 1024
    static let hop = 256
    private static let log2n = vDSP_Length(10)
    private let half = n / 2

    private var amount: AUValue = 0
    private var setup: FFTSetup?
    private var channels = 0

    // Per-channel streaming buffers (up to 2 channels).
    private var ring: [UnsafeMutablePointer<Float>] = []     // last n input samples
    private var accum: [UnsafeMutablePointer<Float>] = []    // overlap-add accumulator
    private var ready: [UnsafeMutablePointer<Float>] = []    // hop samples ready to output
    private var realp: [UnsafeMutablePointer<Float>] = []
    private var imagp: [UnsafeMutablePointer<Float>] = []

    // Shared spectral state.
    private var window: UnsafeMutablePointer<Float>?
    private var frame: UnsafeMutablePointer<Float>?
    private var psd: UnsafeMutablePointer<Float>?           // smoothed power, n/2+1 bins
    private var history: UnsafeMutablePointer<Float>?       // (delayFrames+1) × (n/2+1)
    private var gains: UnsafeMutablePointer<Float>?
    private var smoothed: UnsafeMutablePointer<Float>?
    private var previous: UnsafeMutablePointer<Float>?

    private var writePos = 0, readPos = 0, hopCount = 0
    private var delayFrames = 1, historyIndex = 0
    private var decay: Float = 0.5

    override func setParameter(_ address: AUParameterAddress, _ value: AUValue) {
        if address == 0 { amount = min(max(value, 0), 1) }
    }

    override func parameter(_ address: AUParameterAddress) -> AUValue { address == 0 ? amount : 0 }

    override func prepare(format: AVAudioFormat, maxFrames: Int) throws {
        deallocate()
        let n = Self.n, bins = half + 1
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

        let sr = format.sampleRate
        let hopSeconds = Double(Self.hop) / sr
        delayFrames = max(1, Int((0.05 / hopSeconds).rounded()))           // ~50 ms
        let t60 = 1.0                                                     // typical sanctuary
        let delta = 3 * log(10.0) / t60
        decay = Float(exp(-2 * delta * Double(delayFrames) * hopSeconds))

        psd = buf(bins)
        history = buf((delayFrames + 1) * bins)
        gains = buf(bins, 1)
        smoothed = buf(bins, 1)
        previous = buf(bins, 1)
        writePos = 0; readPos = 0; hopCount = 0; historyIndex = 0
        latencySamples = amount > 0.0005 ? n : 0
    }

    override func deallocate() {
        for p in ring + accum + ready + realp + imagp { p.deallocate() }
        ring = []; accum = []; ready = []; realp = []; imagp = []
        for p in [window, frame, psd, history, gains, smoothed, previous] { p?.deallocate() }
        window = nil; frame = nil; psd = nil; history = nil; gains = nil; smoothed = nil; previous = nil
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

        // Off = straight through with no delay (keeps the preview in lip-sync);
        // the analysis keeps running so switching on is seamless.
        let active = amount > 0.0005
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
                processFrame(channels: ch)
            }
        }
    }

    private func processFrame(channels ch: Int) {
        guard let setup, let window, let frame, let psd, let history, let gains, let smoothed, let previous else { return }
        let n = Self.n, bins = half + 1, mask = n - 1

        // Forward FFT of each channel.
        for c in 0..<ch {
            for k in 0..<n { frame[k] = ring[c][(writePos + k) & mask] * window[k] }
            var split = DSPSplitComplex(realp: realp[c], imagp: imagp[c])
            frame.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
            }
            vDSP_fft_zrip(setup, &split, 1, Self.log2n, FFTDirection(kFFTDirection_Forward))
        }

        // Smoothed power (shared by both channels so the stereo image is kept).
        let slot = history + historyIndex * bins
        let oldIndex = (historyIndex + 1) % (delayFrames + 1)
        let old = history + oldIndex * bins
        for k in 0..<bins {
            var p: Float = 0
            for c in 0..<ch {
                let re: Float, im: Float
                if k == 0 { re = realp[c][0]; im = 0 } else if k == half { re = imagp[c][0]; im = 0 } else { re = realp[c][k]; im = imagp[c][k] }
                p += re * re + im * im
            }
            psd[k] = 0.7 * psd[k] + 0.3 * p / Float(ch)
        }
        // Gains from the level `delayFrames` ago (read before it is overwritten).
        let amt = amount
        if amt > 0.0005 {
            let beta = 0.6 + 1.6 * amt
            let floor = pow(10, -(4 + 14 * amt) / 20)
            for k in 0..<bins {
                let late = decay * old[k]
                gains[k] = min(1, max(floor, 1 - beta * late / max(psd[k], 1e-10)))
            }
            // Smooth across frequency and time to avoid "watery" artefacts.
            smoothed[0] = gains[0]; smoothed[bins - 1] = gains[bins - 1]
            for k in 1..<(bins - 1) { smoothed[k] = 0.25 * gains[k - 1] + 0.5 * gains[k] + 0.25 * gains[k + 1] }
            for k in 0..<bins {
                let g = 0.6 * smoothed[k] + 0.4 * previous[k]
                gains[k] = g
                previous[k] = g
            }
        } else {
            for k in 0..<bins { gains[k] = 1; previous[k] = 1 }
        }
        for k in 0..<bins { slot[k] = psd[k] }
        historyIndex = (historyIndex + 1) % (delayFrames + 1)

        // Apply, inverse FFT, overlap-add.
        let scale = 0.5 / Float(2 * n)        // vDSP round trip = 2n; √Hann² at 75% overlap sums to 2
        for c in 0..<ch {
            let re = realp[c], im = imagp[c]
            if amt > 0.0005 {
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
}
