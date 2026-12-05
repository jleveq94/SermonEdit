import AVFoundation
import AudioToolbox

/// "Less ↔ More" voice isolation.
///
/// Apple's machine-learning Sound Isolation unit runs inside this one at 100%,
/// and its output is blended with the *original* signal, delayed by exactly the
/// isolation's own latency so the two line up sample-for-sample. At 0 the
/// result is the untouched original (no hollow or suppressed voice); at 1 it is
/// fully isolated. Changes are smoothed so moving the slider never clicks.
final class VoiceIsolationKernel: DSPKernel {
    private var target: AUValue = 0
    private var mix: Float = 0
    private var smoothing: Float = 0.001

    private var inner: AUAudioUnit?
    private var innerRender: AURenderBlock?
    private var pullBlock: AURenderPullInputBlock?
    private var scratch: AVAudioPCMBuffer?       // copy of the input, fed to the isolation unit
    private var wet: AVAudioPCMBuffer?
    private var scratchPointers: [UnsafeMutableRawPointer?] = []
    private var wetPointers: [UnsafeMutableRawPointer?] = []

    /// Isolation's own delay; only added to the output while isolation is in use.
    private var innerLatency = 0
    private var delay: [UnsafeMutablePointer<Float>] = []
    private var delaySize = 1
    private var delayWrite = 0
    private var channels = 0

    override func setParameter(_ address: AUParameterAddress, _ value: AUValue) {
        if address == 0 { target = min(max(value, 0), 1) }
    }

    override func parameter(_ address: AUParameterAddress) -> AUValue { address == 0 ? target : 0 }

    override func prepare(format: AVAudioFormat, maxFrames: Int) throws {
        deallocate()
        channels = min(Int(format.channelCount), 2)
        smoothing = Float(1 - exp(-1 / (0.03 * format.sampleRate)))      // ~30 ms glide
        scratch = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(maxFrames))
        wet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(maxFrames))
        scratchPointers = scratch.map { UnsafeMutableAudioBufferListPointer($0.mutableAudioBufferList).map { $0.mData } } ?? []
        wetPointers = wet.map { UnsafeMutableAudioBufferListPointer($0.mutableAudioBufferList).map { $0.mData } } ?? []

        innerLatency = 0
        if let unit = try? AUAudioUnit(componentDescription: BuiltInEffects.soundIsolationDescription, options: []) {
            do {
                try unit.inputBusses[0].setFormat(format)
                try unit.outputBusses[0].setFormat(format)
                unit.maximumFramesToRender = AUAudioFrameCount(maxFrames)
                try unit.allocateRenderResources()
                // Parameter 0 is the unit's wet/dry mix (percent). We do the blending ourselves.
                if let p = unit.parameterTree?.parameter(withAddress: 0) { p.value = p.maxValue }
                inner = unit
                innerRender = unit.renderBlock
                innerLatency = max(0, Int((unit.latency * format.sampleRate).rounded()))
            } catch {
                inner = nil
            }
        }

        delaySize = innerLatency + maxFrames + 1
        for _ in 0..<channels {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: delaySize)
            p.initialize(repeating: 0, count: delaySize)
            delay.append(p)
        }
        delayWrite = 0
        mix = target
        latencySamples = target > 0.0005 && inner != nil ? innerLatency : 0

        let scratchRef = scratch
        pullBlock = { _, _, frames, _, list in
            guard let src = scratchRef else { return kAudioUnitErr_NoConnection }
            let dst = UnsafeMutableAudioBufferListPointer(list)
            let s = UnsafeMutableAudioBufferListPointer(src.mutableAudioBufferList)
            let bytes = Int(frames) * MemoryLayout<Float>.size
            for i in 0..<min(dst.count, s.count) {
                if let d = dst[i].mData {
                    if let from = s[i].mData, d != from { memcpy(d, from, bytes) }
                } else {
                    dst[i].mData = s[i].mData
                }
                dst[i].mDataByteSize = UInt32(bytes)
            }
            return noErr
        }
    }

    override func deallocate() {
        inner?.deallocateRenderResources()
        inner = nil
        innerRender = nil
        pullBlock = nil
        for p in delay { p.deallocate() }
        delay = []
        scratch = nil
        wet = nil
        scratchPointers = []
        wetPointers = []
    }

    override func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer,
                          frames: Int, timestamp: UnsafePointer<AudioTimeStamp>) {
        let ch = min(channels, input.count, output.count)
        guard ch > 0, let scratch, let wet else { return }

        // Keep a copy of the input: the output buffer may be the same memory.
        scratch.frameLength = AVAudioFrameCount(frames)
        let sList = UnsafeMutableAudioBufferListPointer(scratch.mutableAudioBufferList)
        for c in 0..<ch {
            sList[c].mData = scratchPointers[c]
            memcpy(scratchPointers[c]!, input[c].mData!, frames * MemoryLayout<Float>.size)
        }

        // Run the isolation only when it is (or is fading) in use.
        var haveWet = false
        if let innerRender, let pullBlock, target > 0.0005 || mix > 0.0005 {
            wet.frameLength = AVAudioFrameCount(frames)
            let wList = UnsafeMutableAudioBufferListPointer(wet.mutableAudioBufferList)
            for c in 0..<wList.count {
                wList[c].mData = wetPointers[c]
                wList[c].mDataByteSize = UInt32(frames * MemoryLayout<Float>.size)
            }
            var flags = AudioUnitRenderActionFlags()
            haveWet = innerRender(&flags, timestamp, AUAudioFrameCount(frames), 0, wet.mutableAudioBufferList, pullBlock) == noErr
        }

        // Fully off: original audio straight through, no delay (keeps the preview in lip-sync).
        let active = haveWet || mix > 0.0005
        latencySamples = active ? innerLatency : 0
        let wList = UnsafeMutableAudioBufferListPointer(wet.mutableAudioBufferList)
        let lat = active ? innerLatency : 0
        let t = haveWet ? Float(target) : 0
        for c in 0..<ch {
            let src = scratchPointers[c]!.assumingMemoryBound(to: Float.self)
            let dst = output[c].mData!.assumingMemoryBound(to: Float.self)
            let w = haveWet ? wList[min(c, wList.count - 1)].mData?.assumingMemoryBound(to: Float.self) : nil
            let line = delay[c]
            var m = mix
            var pos = delayWrite
            for i in 0..<frames {
                line[pos] = src[i]
                var readPos = pos - lat
                if readPos < 0 { readPos += delaySize }
                let dry = line[readPos]
                m += (t - m) * smoothing
                let wetSample = w?[i] ?? dry
                dst[i] = dry + (wetSample - dry) * m
                pos += 1
                if pos == delaySize { pos = 0 }
            }
            if c == ch - 1 {
                mix = m
                delayWrite = pos
            }
        }
    }
}
