import AVFoundation
import AudioToolbox

/// Apple's built-in Audio Units, wrapped with simple sermon-friendly controls.
final class BuiltInEffects {
    static let soundIsolationDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: fourCC("vois"),
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0)

    static let dynamicsDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_DynamicsProcessor,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0)

    static let limiterDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0)

    static var isSoundIsolationAvailable: Bool {
        !AVAudioUnitComponentManager.shared().components(matching: soundIsolationDescription).isEmpty
    }

    /// Voice isolation with a true "less ↔ more" blend (see VoiceIsolationKernel).
    let isolation: AVAudioUnitEffect?
    /// Room-echo removal (see DeReverbKernel).
    let deReverb: AVAudioUnitEffect
    let eq: AVAudioUnitEQ
    let leveler: AVAudioUnitEffect

    init() {
        _ = CustomUnits.register
        isolation = Self.isSoundIsolationAvailable ? AVAudioUnitEffect(audioComponentDescription: CustomUnits.voiceIsolation) : nil
        deReverb = AVAudioUnitEffect(audioComponentDescription: CustomUnits.deReverb)
        eq = AVAudioUnitEQ(numberOfBands: 5)
        leveler = AVAudioUnitEffect(audioComponentDescription: Self.dynamicsDescription)
    }

    /// Nodes in processing order.
    var nodes: [AVAudioNode] {
        var list: [AVAudioNode] = []
        if let isolation { list.append(isolation) }
        list.append(deReverb)
        list.append(eq)
        list.append(leveler)
        return list
    }

    func apply(_ s: AudioSettings) {
        // Voice isolation and de-reverb: 0 = untouched original, 1 = strongest.
        if let isolation { CustomUnits.setAmount(isolation, s.voiceIsolationAmount) }
        CustomUnits.setAmount(deReverb, s.deReverb)

        // EQ
        let b = eq.bands
        b[0].filterType = .highPass
        b[0].frequency = Float(s.lowCutFrequency)
        b[0].bandwidth = 0.5
        b[0].bypass = !s.lowCutEnabled

        b[1].filterType = .lowShelf
        b[1].frequency = 150
        b[1].gain = Float(s.warmth)
        b[1].bypass = abs(s.warmth) < 0.05

        b[2].filterType = .parametric
        b[2].frequency = 350
        b[2].bandwidth = 1.2
        b[2].gain = Float(s.mudCut)
        b[2].bypass = abs(s.mudCut) < 0.05

        b[3].filterType = .parametric
        b[3].frequency = 3500
        b[3].bandwidth = 1.5
        b[3].gain = Float(s.presence)
        b[3].bypass = abs(s.presence) < 0.05

        b[4].filterType = .highShelf
        b[4].frequency = 10_000
        b[4].gain = Float(s.air)
        b[4].bypass = abs(s.air) < 0.05
        eq.globalGain = 0

        // Leveler (compressor) + gentle noise gate (downward expander)
        leveler.bypass = !s.levelerEnabled && !s.gateEnabled
        let au = leveler.audioUnit
        func set(_ id: Int, _ v: Double) {
            AudioUnitSetParameter(au, AudioUnitParameterID(id), kAudioUnitScope_Global, 0, AudioUnitParameterValue(v), 0)
        }
        let amt = min(max(s.levelerAmount, 0), 1)
        if s.levelerEnabled {
            set(Int(kDynamicsProcessorParam_Threshold), -12 - 18 * amt)   // dB
            set(Int(kDynamicsProcessorParam_HeadRoom), 10 - 7 * amt)      // dB; smaller = firmer
            set(Int(kDynamicsProcessorParam_AttackTime), 0.008)
            set(Int(kDynamicsProcessorParam_ReleaseTime), 0.25)
            set(6 /* OverallGain / MasterGain */, 4 * amt)
        } else {
            set(Int(kDynamicsProcessorParam_Threshold), 20)
            set(Int(kDynamicsProcessorParam_HeadRoom), 40)
            set(6, 0)
        }
        let gate = min(max(s.gateAmount, 0), 1)
        if s.gateEnabled {
            set(Int(kDynamicsProcessorParam_ExpansionRatio), 1 + 3 * gate)
            set(Int(kDynamicsProcessorParam_ExpansionThreshold), -65 + 20 * gate)
        } else {
            set(Int(kDynamicsProcessorParam_ExpansionRatio), 1)
            set(Int(kDynamicsProcessorParam_ExpansionThreshold), -100)
        }
    }

    static func makeLimiter() -> AVAudioUnitEffect {
        let lim = AVAudioUnitEffect(audioComponentDescription: limiterDescription)
        AudioUnitSetParameter(lim.audioUnit, AudioUnitParameterID(kLimiterParam_AttackTime), kAudioUnitScope_Global, 0, 0.005, 0)
        AudioUnitSetParameter(lim.audioUnit, AudioUnitParameterID(kLimiterParam_DecayTime), kAudioUnitScope_Global, 0, 0.08, 0)
        AudioUnitSetParameter(lim.audioUnit, AudioUnitParameterID(kLimiterParam_PreGain), kAudioUnitScope_Global, 0, 0, 0)
        return lim
    }
}

func fourCC(_ s: String) -> FourCharCode {
    s.utf8.prefix(4).reduce(0) { ($0 << 8) | FourCharCode($1) }
}

func fourCCString(_ code: FourCharCode) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
    return String(bytes: bytes, encoding: .macOSRoman) ?? "????"
}
