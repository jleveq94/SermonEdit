import AVFoundation

/// Final-output limiter: sets the overall level, then makes sure no peak ever
/// goes over the ceiling.
///
/// * **Gain** (parameter 0, dB) raises or lowers the whole mix.
/// * **Ceiling** (parameter 1, dBTP) is the highest any peak may reach.
///   Peaks are found on a 4× oversampled copy, so the peaks *between* samples
///   that appear after MP3/AAC encoding are caught too ("true peak").
/// * **On** (parameter 2, 0 or 1). Off = straight through, no delay.
///
/// Method: 1.5 ms look-ahead. The gain needed for each sample is held for the
/// look-ahead time, released smoothly (100 ms), then averaged over the
/// look-ahead time. Every peak is turned down before it arrives, so the
/// ceiling is never crossed and nothing clicks or distorts.
final class LimiterKernel: DSPKernel {
    static let taps = 12                     // per interpolation phase
    private static let detectorDelay = taps / 2
    private static let safetyMargin: Float = 0.2   // dB under the ceiling, for gain modulation

    private var gainDB: AUValue = 0
    private var ceilingDB: AUValue = -1
    private var enabled: AUValue = 1

    private var channels = 0
    private var lookahead = 72
    private var releaseCoef: Float = 0.0002
    private var gainSmoothing: Float = 0.001
    private var currentGain: Float = 1

    private var phases: UnsafeMutablePointer<Float>?          // 3 × taps
    private var history: [UnsafeMutablePointer<Float>] = []   // 2 × taps (mirrored ring)
    private var delayLine: [UnsafeMutablePointer<Float>] = [] // lookahead
    private var historyPos = 0, delayPos = 0

    // Sliding minimum of the needed gain (monotonic queue as a ring).
    private var queueIndex: UnsafeMutablePointer<Int>?
    private var queueValue: UnsafeMutablePointer<Float>?
    private var queueHead = 0, queueCount = 0, queueCapacity = 1
    private var sampleCount = 0

    private var released: Float = 1
    private var box: UnsafeMutablePointer<Float>?
    private var boxSum: Double = 0
    private var boxPos = 0

    /// Deepest gain reduction (dB, positive) since the meter last read it.
    /// Written on the audio thread, read by the UI; a lost update only delays the meter.
    private(set) var gainReductionSinceRead: Float = 0

    func takeGainReduction() -> Float {
        let v = gainReductionSinceRead
        gainReductionSinceRead = 0
        return v
    }

    override func setParameter(_ address: AUParameterAddress, _ value: AUValue) {
        switch address {
        case 0: gainDB = min(max(value, -30), 24)
        case 1: ceilingDB = min(max(value, -6), 0)
        case 2: enabled = value > 0.5 ? 1 : 0
        default: break
        }
    }

    override func parameter(_ address: AUParameterAddress) -> AUValue {
        switch address {
        case 0: return gainDB
        case 1: return ceilingDB
        case 2: return enabled
        default: return 0
        }
    }

    private var isOn: Bool { enabled > 0.5 }

    override func prepare(format: AVAudioFormat, maxFrames: Int) throws {
        deallocate()
        let sr = format.sampleRate
        channels = min(Int(format.channelCount), 2)
        lookahead = max(8, Int((0.0015 * sr).rounded()))
        releaseCoef = Float(1 - exp(-1 / (0.1 * sr)))
        gainSmoothing = Float(1 - exp(-1 / (0.02 * sr)))
        currentGain = pow(10, gainDB / 20)

        // Windowed-sinc interpolator for the points ¼, ½ and ¾ between samples.
        let taps = Self.taps
        let p = UnsafeMutablePointer<Float>.allocate(capacity: 3 * taps)
        func besselI0(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0
            for k in 1..<30 { term *= (x / (2 * Double(k))) * (x / (2 * Double(k))); sum += term }
            return sum
        }
        let beta = 6.0
        for phase in 0..<3 {
            let frac = Double(phase + 1) / 4
            var total = 0.0
            var row = [Double](repeating: 0, count: taps)
            for j in 0..<taps {
                let x = Double(j - (taps / 2 - 1)) - frac
                let sinc = x == 0 ? 1 : sin(Double.pi * x) / (Double.pi * x)
                let r = 2 * Double(j) / Double(taps - 1) - 1
                let kaiser = besselI0(beta * sqrt(max(0, 1 - r * r))) / besselI0(beta)
                row[j] = sinc * kaiser
                total += row[j]
            }
            for j in 0..<taps { p[phase * taps + j] = Float(row[j] / total) }
        }
        phases = p

        for _ in 0..<channels {
            let h = UnsafeMutablePointer<Float>.allocate(capacity: 2 * taps)
            h.initialize(repeating: 0, count: 2 * taps)
            history.append(h)
            let d = UnsafeMutablePointer<Float>.allocate(capacity: lookahead)
            d.initialize(repeating: 0, count: lookahead)
            delayLine.append(d)
        }
        queueCapacity = lookahead + 2
        queueIndex = UnsafeMutablePointer<Int>.allocate(capacity: queueCapacity)
        queueIndex!.initialize(repeating: 0, count: queueCapacity)
        queueValue = UnsafeMutablePointer<Float>.allocate(capacity: queueCapacity)
        queueValue!.initialize(repeating: 1, count: queueCapacity)
        box = UnsafeMutablePointer<Float>.allocate(capacity: lookahead)
        box!.initialize(repeating: 1, count: lookahead)
        boxSum = Double(lookahead)
        boxPos = 0; historyPos = 0; delayPos = 0
        queueHead = 0; queueCount = 0; sampleCount = 0
        released = 1
        latencySamples = isOn ? lookahead + Self.detectorDelay : 0
    }

    override func deallocate() {
        phases?.deallocate(); phases = nil
        for p in history + delayLine { p.deallocate() }
        history = []; delayLine = []
        queueIndex?.deallocate(); queueIndex = nil
        queueValue?.deallocate(); queueValue = nil
        box?.deallocate(); box = nil
    }

    override func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer,
                          frames: Int, timestamp: UnsafePointer<AudioTimeStamp>) {
        let ch = min(channels, input.count, output.count)
        guard ch > 0, let phases, let queueIndex, let queueValue, let box else { return }
        let on = isOn
        latencySamples = on ? lookahead + Self.detectorDelay : 0
        let targetGain: Float = pow(10, gainDB / 20)
        let ceiling: Float = pow(10, (ceilingDB - Self.safetyMargin) / 20)
        let taps = Self.taps
        let centreOffset = taps / 2 - 1
        var minGain: Float = 1

        // Fixed-size, no allocation on the audio thread.
        let inA = input[0].mData!.assumingMemoryBound(to: Float.self)
        let outA = output[0].mData!.assumingMemoryBound(to: Float.self)
        let inB = ch > 1 ? input[1].mData!.assumingMemoryBound(to: Float.self) : inA
        let outB = ch > 1 ? output[1].mData!.assumingMemoryBound(to: Float.self) : outA

        for i in 0..<frames {
            currentGain += (targetGain - currentGain) * gainSmoothing

            // Newest sample into each channel's mirrored history; find the peak
            // (including between samples) of the sample `detectorDelay` ago.
            var peak: Float = 0
            var centres: (Float, Float) = (0, 0)
            for c in 0..<ch {
                let s = (c == 0 ? inA[i] : inB[i]) * currentGain
                let h = history[c]
                h[historyPos] = s
                h[historyPos + taps] = s
                let w = h + historyPos + 1          // oldest … newest, contiguous
                let centre = w[centreOffset]
                if c == 0 { centres.0 = centre } else { centres.1 = centre }
                peak = max(peak, abs(centre))
                for phase in 0..<3 {
                    let coef = phases + phase * taps
                    var v: Float = 0
                    for j in 0..<taps { v += coef[j] * w[j] }
                    peak = max(peak, abs(v))
                }
            }
            historyPos = (historyPos + 1) % taps

            guard on else {
                // Straight through (gain still applies, so the setting is heard).
                // The delay line keeps filling, so switching on never clicks.
                let a = inA[i] * currentGain, b = inB[i] * currentGain   // read first (may be in-place)
                outA[i] = a
                if ch > 1 { outB[i] = b }
                delayLine[0][delayPos] = centres.0
                if ch > 1 { delayLine[1][delayPos] = centres.1 }
                delayPos = (delayPos + 1) % lookahead
                continue
            }

            // Gain this sample needs, then the lowest need over the look-ahead window.
            let need: Float = peak > ceiling ? ceiling / peak : 1
            while queueCount > 0 {
                let back = (queueHead + queueCount - 1) % queueCapacity
                if queueValue[back] >= need { queueCount -= 1 } else { break }
            }
            let slot = (queueHead + queueCount) % queueCapacity
            queueIndex[slot] = sampleCount
            queueValue[slot] = need
            queueCount += 1
            while queueIndex[queueHead] <= sampleCount - (lookahead + 1) {
                queueHead = (queueHead + 1) % queueCapacity
                queueCount -= 1
            }
            sampleCount += 1
            let held = queueValue[queueHead]

            // Instant attack (smoothed below), gentle release.
            released = held < released ? held : released + (held - released) * releaseCoef
            boxSum += Double(released - box[boxPos])
            box[boxPos] = released
            boxPos = (boxPos + 1) % lookahead
            let g = Float(boxSum / Double(lookahead))
            minGain = min(minGain, g)

            let dA = delayLine[0]
            outA[i] = dA[delayPos] * g
            dA[delayPos] = centres.0
            if ch > 1 {
                let dB = delayLine[1]
                outB[i] = dB[delayPos] * g
                dB[delayPos] = centres.1
            }
            delayPos = (delayPos + 1) % lookahead
        }

        // Keep the running sum exact over long sessions.
        if sampleCount % (1 << 20) < frames {
            var s = 0.0
            for k in 0..<lookahead { s += Double(box[k]) }
            boxSum = s
        }
        if minGain < 0.9999 {
            gainReductionSinceRead = max(gainReductionSinceRead, -20 * log10(max(minGain, 1e-6)))
        }
    }
}
