import AVFoundation
import AudioToolbox

/// Processing core of one of SermonEdit's own Audio Units.
class DSPKernel {
    /// Delay the unit adds, reported to the host for latency compensation.
    var latencySamples = 0

    func prepare(format: AVAudioFormat, maxFrames: Int) throws {}
    func deallocate() {}
    func setParameter(_ address: AUParameterAddress, _ value: AUValue) {}
    func parameter(_ address: AUParameterAddress) -> AUValue { 0 }

    /// `output` may point at the same memory as `input` (in-place).
    func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer,
                 frames: Int, timestamp: UnsafePointer<AudioTimeStamp>) {}
}

struct ParamSpec {
    var address: AUParameterAddress
    var identifier: String
    var name: String
    var range: ClosedRange<AUValue>
    var defaultValue: AUValue
}

/// Minimal in-process effect Audio Unit that runs a `DSPKernel`.
class KernelAudioUnit: AUAudioUnit {
    class func makeKernel() -> DSPKernel { DSPKernel() }
    class var parameterSpecs: [ParamSpec] { [] }

    private(set) var kernel: DSPKernel!
    private var inBus: AUAudioUnitBus!
    private var outBus: AUAudioUnitBus!
    private var inputs: AUAudioUnitBusArray!
    private var outputs: AUAudioUnitBusArray!
    private var inputPCM: AVAudioPCMBuffer?
    private var inputPointers: [UnsafeMutableRawPointer?] = []

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        let kernel = type(of: self).makeKernel()
        self.kernel = kernel
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        inBus = try AUAudioUnitBus(format: format)
        outBus = try AUAudioUnitBus(format: format)
        inputs = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inBus])
        outputs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outBus])
        maximumFramesToRender = 4096

        let specs = type(of: self).parameterSpecs
        let params = specs.map { s in
            AUParameterTree.createParameter(withIdentifier: s.identifier, name: s.name, address: s.address,
                                            min: s.range.lowerBound, max: s.range.upperBound, unit: .generic,
                                            unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable],
                                            valueStrings: nil, dependentParameters: nil)
        }
        let tree = AUParameterTree.createTree(withChildren: params)
        tree.implementorValueObserver = { p, v in kernel.setParameter(p.address, v) }
        tree.implementorValueProvider = { p in kernel.parameter(p.address) }
        parameterTree = tree
        for s in specs { kernel.setParameter(s.address, s.defaultValue) }
    }

    override var inputBusses: AUAudioUnitBusArray { inputs }
    override var outputBusses: AUAudioUnitBusArray { outputs }
    override var canProcessInPlace: Bool { true }
    override var latency: TimeInterval {
        Double(kernel.latencySamples) / max(outBus.format.sampleRate, 1)
    }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        let format = inBus.format
        guard format.channelCount == outBus.format.channelCount,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: maximumFramesToRender) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FormatNotSupported))
        }
        inputPCM = pcm
        inputPointers = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList).map { $0.mData }
        try kernel.prepare(format: format, maxFrames: Int(maximumFramesToRender))
    }

    override func deallocateRenderResources() {
        kernel.deallocate()
        inputPCM = nil
        inputPointers = []
        super.deallocateRenderResources()
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        { [unowned self] _, timestamp, frameCount, _, outputData, _, pullInput in
            guard let pullInput, let pcm = self.inputPCM else { return kAudioUnitErr_NoConnection }
            guard frameCount <= pcm.frameCapacity else { return kAudioUnitErr_TooManyFramesToProcess }
            pcm.frameLength = frameCount
            let inList = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
            let bytes = frameCount * UInt32(MemoryLayout<Float>.size)
            for i in 0..<min(inList.count, self.inputPointers.count) {
                inList[i].mData = self.inputPointers[i]        // upstream may have swapped them last time
                inList[i].mDataByteSize = bytes
            }
            var flags = AudioUnitRenderActionFlags()
            let status = pullInput(&flags, timestamp, frameCount, 0, pcm.mutableAudioBufferList)
            if status != noErr { return status }

            let outList = UnsafeMutableAudioBufferListPointer(outputData)
            for i in 0..<min(outList.count, inList.count) {
                if outList[i].mData == nil { outList[i].mData = inList[i].mData }
                outList[i].mDataByteSize = bytes
            }
            self.kernel.process(input: inList, output: outList, frames: Int(frameCount), timestamp: timestamp)
            return noErr
        }
    }
}

/// SermonEdit's own effects, registered for in-process use.
enum CustomUnits {
    static let manufacturer = fourCC("SrmE")

    static let speechCleanup = AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: fourCC("spcl"),
        componentManufacturer: manufacturer, componentFlags: 0, componentFlagsMask: 0)

    static let limiter = AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: fourCC("lmtr"),
        componentManufacturer: manufacturer, componentFlags: 0, componentFlagsMask: 0)

    static let voiceIsolation = AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: fourCC("visb"),
        componentManufacturer: manufacturer, componentFlags: 0, componentFlagsMask: 0)

    static let register: Void = {
        AUAudioUnit.registerSubclass(SpeechCleanupUnit.self, as: speechCleanup, name: "SermonEdit: Noise & Echo Clean-Up", version: 1)
        AUAudioUnit.registerSubclass(LimiterUnit.self, as: limiter, name: "SermonEdit: Limiter", version: 1)
        AUAudioUnit.registerSubclass(VoiceIsolationUnit.self, as: voiceIsolation, name: "SermonEdit: Voice Isolation", version: 1)
    }()

    /// Sets parameter 0 ("amount", 0…1) on one of our units.
    static func setAmount(_ node: AVAudioUnit, _ value: Double) {
        setParameter(node, 0, min(max(value, 0), 1))
    }

    /// Sets one parameter on one of our units, whichever way it was instantiated.
    static func setParameter(_ node: AVAudioUnit, _ address: AUParameterAddress, _ value: Double) {
        let v = AUValue(value)
        node.auAudioUnit.parameterTree?.parameter(withAddress: address)?.value = v
        AudioUnitSetParameter(node.audioUnit, AudioUnitParameterID(address), kAudioUnitScope_Global, 0, v, 0)
    }
}

// MARK: - Units

final class SpeechCleanupUnit: KernelAudioUnit {
    override class func makeKernel() -> DSPKernel { SpeechCleanupKernel() }
    override class var parameterSpecs: [ParamSpec] {
        [ParamSpec(address: 0, identifier: "noise", name: "Noise Reduction", range: 0...1, defaultValue: 0),
         ParamSpec(address: 1, identifier: "reverb", name: "De-Reverb", range: 0...1, defaultValue: 0)]
    }
}

final class LimiterUnit: KernelAudioUnit {
    override class func makeKernel() -> DSPKernel { LimiterKernel() }
    override class var parameterSpecs: [ParamSpec] {
        [ParamSpec(address: 0, identifier: "gain", name: "Gain", range: -30...24, defaultValue: 0),
         ParamSpec(address: 1, identifier: "ceiling", name: "Ceiling", range: -6...0, defaultValue: -1),
         ParamSpec(address: 2, identifier: "on", name: "On", range: 0...1, defaultValue: 1)]
    }
}

final class VoiceIsolationUnit: KernelAudioUnit {
    override class func makeKernel() -> DSPKernel { VoiceIsolationKernel() }
    override class var parameterSpecs: [ParamSpec] {
        [ParamSpec(address: 0, identifier: "amount", name: "Amount", range: 0...1, defaultValue: 0)]
    }
}
