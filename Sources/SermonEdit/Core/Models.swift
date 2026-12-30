import CoreMedia
import Foundation

// MARK: - Editing

/// A span of time in the original (source) recording, in seconds.
struct TimeSpan: Codable, Equatable, Hashable, Identifiable {
    var id = UUID()
    var start: Double
    var end: Double

    var duration: Double { max(0, end - start) }

    func contains(_ t: Double) -> Bool { t >= start && t < end }
}

// MARK: - Picture

/// One colour wheel (lift / gamma / gain). `x`,`y` is the puck position inside
/// the unit circle (screen orientation, y points down). `master` is the
/// brightness slider under the wheel.
struct WheelValue: Codable, Equatable {
    var x: Double = 0
    var y: Double = 0
    var master: Double = 0

    var isNeutral: Bool { abs(x) < 0.0005 && abs(y) < 0.0005 && abs(master) < 0.0005 }
}

/// Camera-style white balance: per-channel gains applied in linear light,
/// right after exposure. Set by the skin-tone / white eyedroppers.
struct WhiteBalance: Codable, Equatable {
    var r: Double = 1
    var g: Double = 1
    var b: Double = 1

    var isNeutral: Bool { abs(r - 1) < 0.0005 && abs(g - 1) < 0.0005 && abs(b - 1) < 0.0005 }
}

struct VideoGrade: Codable, Equatable {
    // White balance (eyedropper)
    var whiteBalance = WhiteBalance()

    // Light
    var exposure: Double = 0      // stops, -2 ... 2
    var brightness: Double = 0    // midtones, -1 ... 1
    var contrast: Double = 0      // -1 ... 1
    var highlights: Double = 0    // highlight recovery, 0 ... 1
    var shadows: Double = 0       // -1 ... 1
    var blacks: Double = 0        // -1 (lift) ... 1 (deepen)

    // Colour
    var temperature: Double = 0   // -100 (cooler) ... 100 (warmer)
    var tint: Double = 0          // -100 (green) ... 100 (magenta)
    var saturation: Double = 1    // 0 ... 2
    var vibrance: Double = 0      // -1 ... 1

    // Wheels
    var lift = WheelValue()
    var gamma = WheelValue()
    var gain = WheelValue()

    // Detail
    var denoise: Double = 0       // 0 ... 1
    var sharpen: Double = 0       // 0 ... 1

    // Creative LUT
    var lutPath: String?
    var lutIntensity: Double = 1  // 0 ... 1
}

extension VideoGrade {
    /// Tolerant decoding: settings missing from older projects / saved Looks
    /// fall back to their defaults instead of failing to load.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func d<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        whiteBalance = d(.whiteBalance, whiteBalance)
        exposure = d(.exposure, exposure)
        brightness = d(.brightness, brightness)
        contrast = d(.contrast, contrast)
        highlights = d(.highlights, highlights)
        shadows = d(.shadows, shadows)
        blacks = d(.blacks, blacks)
        temperature = d(.temperature, temperature)
        tint = d(.tint, tint)
        saturation = d(.saturation, saturation)
        vibrance = d(.vibrance, vibrance)
        lift = d(.lift, lift)
        gamma = d(.gamma, gamma)
        gain = d(.gain, gain)
        denoise = d(.denoise, denoise)
        sharpen = d(.sharpen, sharpen)
        lutPath = d(.lutPath, lutPath)
        lutIntensity = d(.lutIntensity, lutIntensity)
    }
}

// MARK: - Titles

enum TitleStyle: String, Codable, CaseIterable, Identifiable {
    case lowerThird
    case centered

    var id: String { rawValue }
    var label: String {
        switch self {
        case .lowerThird: return "Lower third"
        case .centered: return "Centered"
        }
    }
}

struct TitleOverlay: Codable, Equatable, Identifiable {
    var id = UUID()
    var style: TitleStyle = .lowerThird
    var title: String = "Sermon Title"
    var subtitle: String = "Speaker Name"
    /// Start time in the source recording, seconds.
    var start: Double = 0
    var duration: Double = 8

    static let fadeDuration = 0.5

    /// 0...1 visibility at a source time, including fades.
    func opacity(at t: Double) -> Double {
        let end = start + duration
        guard t >= start, t < end else { return 0 }
        let fade = min(Self.fadeDuration, duration / 2)
        guard fade > 0 else { return 1 }
        return min(1, (t - start) / fade, (end - t) / fade)
    }
}

// MARK: - Audio

enum ChannelMode: String, Codable, CaseIterable, Identifiable {
    case stereo
    case leftOnly
    case rightOnly
    case monoMix

    var id: String { rawValue }
    var label: String {
        switch self {
        case .stereo: return "Stereo (as recorded)"
        case .leftOnly: return "Use left channel only"
        case .rightOnly: return "Use right channel only"
        case .monoMix: return "Mix both to mono"
        }
    }
}

/// A third-party (or Apple) Audio Unit effect, e.g. a Waves plugin.
struct PluginSlot: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var manufacturer: String
    var componentType: UInt32
    var componentSubType: UInt32
    var componentManufacturer: UInt32
    var bypassed = false
    /// The plugin's full state (binary property list), so settings survive
    /// re-opening the project and are used for export.
    var state: Data?
}

struct AudioSettings: Codable, Equatable {
    var channelMode: ChannelMode = .stereo

    // Clean-up
    /// Kept for older projects; `voiceIsolationAmount` alone now decides (0 = off).
    var voiceIsolation = false
    var voiceIsolationAmount: Double = 0    // 0 (off, original sound) ... 1 (fully isolated)
    var noiseReduction: Double = 0          // 0 (off) ... 1 (strong background-noise removal)
    var deReverb: Double = 0                // 0 (off) ... 1 (strong room-echo removal)
    var lowCutEnabled = true
    var lowCutFrequency: Double = 80        // Hz

    // Tone (dB)
    var warmth: Double = 0      // low shelf 150 Hz, -6 ... 6
    var mudCut: Double = 0      // 350 Hz bell, -8 ... 0
    var presence: Double = 0    // 3.5 kHz bell, -4 ... 8
    var air: Double = 0         // 10 kHz shelf, -4 ... 6

    // Dynamics
    var levelerEnabled = true
    var levelerAmount: Double = 0.5        // 0 ... 1
    var gateEnabled = false
    var gateAmount: Double = 0.3           // 0 ... 1

    // Final limiter (last in the chain, after plugins)
    var limiterEnabled = true
    var limiterGain: Double = 0            // dB, -12 ... 24
    var limiterCeiling: Double = -1        // dBTP, highest a peak may reach
    /// Which loudness the guide in the Limiter aims for.
    var loudnessGuide: LoudnessTarget = .web

    /// Volume for listening while editing (dB). Never changes the export.
    var previewGain: Double = 0

    /// Third-party plugins, processed after the built-in clean-up and tone,
    /// before the final limiter.
    var plugins: [PluginSlot] = []

    static let natural = AudioSettings()
}

extension AudioSettings {
    /// Tolerant decoding: settings missing from older projects / saved Looks
    /// fall back to their defaults instead of failing to load.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func d<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        channelMode = d(.channelMode, channelMode)
        voiceIsolation = d(.voiceIsolation, voiceIsolation)
        voiceIsolationAmount = d(.voiceIsolationAmount, voiceIsolationAmount)
        noiseReduction = d(.noiseReduction, noiseReduction)
        deReverb = d(.deReverb, deReverb)
        lowCutEnabled = d(.lowCutEnabled, lowCutEnabled)
        lowCutFrequency = d(.lowCutFrequency, lowCutFrequency)
        warmth = d(.warmth, warmth)
        mudCut = d(.mudCut, mudCut)
        presence = d(.presence, presence)
        air = d(.air, air)
        levelerEnabled = d(.levelerEnabled, levelerEnabled)
        levelerAmount = d(.levelerAmount, levelerAmount)
        gateEnabled = d(.gateEnabled, gateEnabled)
        gateAmount = d(.gateAmount, gateAmount)
        limiterEnabled = d(.limiterEnabled, limiterEnabled)
        limiterGain = d(.limiterGain, limiterGain)
        limiterCeiling = d(.limiterCeiling, limiterCeiling)
        loudnessGuide = d(.loudnessGuide, loudnessGuide)
        if loudnessGuide.lufs == nil { loudnessGuide = .web }
        previewGain = d(.previewGain, previewGain)
        plugins = d(.plugins, plugins)
        // Older versions had an on/off switch plus an amount: off now means 0.
        if !c.contains(.deReverb) && !voiceIsolation { voiceIsolationAmount = 0 }
        voiceIsolation = voiceIsolationAmount > 0
    }
}

struct AudioPreset: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var apply: (inout AudioSettings) -> Void

    static func == (a: AudioPreset, b: AudioPreset) -> Bool { a.name == b.name }

    static let all: [AudioPreset] = [
        AudioPreset(name: "Flat (no tone change)") { s in
            s.warmth = 0; s.mudCut = 0; s.presence = 0; s.air = 0
        },
        AudioPreset(name: "Clear Voice") { s in
            s.warmth = 0; s.mudCut = -3; s.presence = 3; s.air = 2
            s.lowCutEnabled = true; s.lowCutFrequency = 90
        },
        AudioPreset(name: "Warm Voice") { s in
            s.warmth = 2; s.mudCut = -2; s.presence = 1.5; s.air = 1
            s.lowCutEnabled = true; s.lowCutFrequency = 70
        },
        AudioPreset(name: "Broadcast") { s in
            s.warmth = 1.5; s.mudCut = -4; s.presence = 4; s.air = 3
            s.lowCutEnabled = true; s.lowCutFrequency = 100
            s.levelerEnabled = true; s.levelerAmount = 0.75
        },
        AudioPreset(name: "Boomy Room Fix") { s in
            s.warmth = -2; s.mudCut = -6; s.presence = 3; s.air = 1.5
            s.lowCutEnabled = true; s.lowCutFrequency = 120
        },
    ]
}

// MARK: - Export

enum ExportFormat: String, Codable, CaseIterable, Identifiable {
    case hevc10
    case h264
    case prores

    var id: String { rawValue }
    var label: String {
        switch self {
        case .hevc10: return "YouTube / Web — HEVC 10-bit (best quality, .mp4)"
        case .h264: return "Most compatible — H.264 (.mp4)"
        case .prores: return "Archive master — ProRes 422 HQ (.mov, very large)"
        }
    }
    var fileExtension: String { self == .prores ? "mov" : "mp4" }
}

enum ExportQuality: String, Codable, CaseIterable, Identifiable {
    case small
    case high
    case maximum
    var id: String { rawValue }
    var label: String {
        switch self {
        case .small: return "Small file — looks great on YouTube and the web"
        case .high: return "High"
        case .maximum: return "Maximum (bigger file)"
        }
    }
}

/// Output resolution. The picture is never scaled up.
enum ExportResolution: String, Codable, CaseIterable, Identifiable {
    case original
    case uhd2160
    case qhd1440
    case hd1080
    case hd720
    case sd540

    var id: String { rawValue }

    /// Height of the output (for landscape video), nil = same as the recording.
    var height: Int? {
        switch self {
        case .original: return nil
        case .uhd2160: return 2160
        case .qhd1440: return 1440
        case .hd1080: return 1080
        case .hd720: return 720
        case .sd540: return 540
        }
    }

    var name: String {
        switch self {
        case .original: return "Same as recording"
        case .uhd2160: return "4K"
        case .qhd1440: return "1440p"
        case .hd1080: return "1080p Full HD"
        case .hd720: return "720p HD"
        case .sd540: return "540p"
        }
    }

    /// The frame size this gives for a recording (even numbers, never larger than the source).
    func outputSize(for source: CGSize) -> CGSize {
        let short = min(source.width, source.height)
        guard let h = height, short > 0, CGFloat(h) < short else { return source }
        let scale = CGFloat(h) / short
        func even(_ v: CGFloat) -> CGFloat { max(2, (v * scale / 2).rounded() * 2) }
        return CGSize(width: even(source.width), height: even(source.height))
    }

    /// Choices that make sense for this recording: the original plus every smaller size.
    static func choices(for source: CGSize) -> [ExportResolution] {
        let short = min(source.width, source.height)
        return allCases.filter { r in r.height.map { CGFloat($0) < short } ?? true }
    }

    func label(for source: CGSize) -> String {
        let o = outputSize(for: source)
        return "\(name) (\(Int(o.width)) × \(Int(o.height)))"
    }
}

enum LoudnessTarget: String, Codable, CaseIterable, Identifiable {
    case web       // -14 LUFS (YouTube, Facebook, web)
    case podcast   // -16 LUFS (Apple Podcasts, Spotify)
    case off       // keep the level the Limiter gives (what you hear)

    var id: String { rawValue }
    var lufs: Double? {
        switch self {
        case .web: return -14
        case .podcast: return -16
        case .off: return nil
        }
    }
    var label: String {
        switch self {
        case .web: return "YouTube / Web (-14 LUFS)"
        case .podcast: return "Podcast (-16 LUFS)"
        case .off: return "As set in the Limiter (no change)"
        }
    }
}

enum AudioFileFormat: String, Codable, CaseIterable, Identifiable {
    case mp3
    case m4a
    case wav

    var id: String { rawValue }
    var fileExtension: String { rawValue }
    var label: String {
        switch self {
        case .mp3: return "MP3 — works with every podcast host"
        case .m4a: return "M4A (AAC 192 kbps) — slightly better quality per MB"
        case .wav: return "WAV (24-bit) — lossless, very large"
        }
    }
}

enum MP3Quality: String, Codable, CaseIterable, Identifiable {
    case mono96
    case mono128
    case stereo192

    var id: String { rawValue }
    var bitrate: Int {
        switch self {
        case .mono96: return 96
        case .mono128: return 128
        case .stereo192: return 192
        }
    }
    var mono: Bool { self != .stereo192 }
    var label: String {
        switch self {
        case .mono96: return "Mono 96 kbps — smallest (~43 MB per hour)"
        case .mono128: return "Mono 128 kbps — recommended for speech (~58 MB per hour)"
        case .stereo192: return "Stereo 192 kbps — if there is music (~86 MB per hour)"
        }
    }
}

struct ExportSettings: Codable, Equatable {
    var format: ExportFormat = .hevc10
    var quality: ExportQuality = .small
    var resolution: ExportResolution = .hd1080
    /// Recordings above 30 fps (50/60) are exported at half the frame rate.
    var limitFrameRate = true
    var videoLoudness: LoudnessTarget = .web
    var exportVideo = true
    var exportAudioOnly = false
    var audioOnlyLoudness: LoudnessTarget = .podcast
    var audioOnlyFormat: AudioFileFormat = .mp3
    var mp3Quality: MP3Quality = .mono128

    init() {}

    /// Small, good-quality settings for YouTube and church websites.
    static var smallForWeb: ExportSettings {
        var e = ExportSettings()
        e.format = .hevc10; e.quality = .small; e.resolution = .hd1080; e.limitFrameRate = true
        return e
    }

    /// Tolerant decoding. Projects saved before these options existed keep
    /// exporting exactly as before (full resolution and frame rate).
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func d<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        format = d(.format, format)
        quality = d(.quality, ExportQuality.high)
        resolution = d(.resolution, ExportResolution.original)
        limitFrameRate = d(.limitFrameRate, false)
        videoLoudness = d(.videoLoudness, videoLoudness)
        exportVideo = d(.exportVideo, exportVideo)
        exportAudioOnly = d(.exportAudioOnly, exportAudioOnly)
        audioOnlyLoudness = d(.audioOnlyLoudness, audioOnlyLoudness)
        audioOnlyFormat = d(.audioOnlyFormat, audioOnlyFormat)
        mp3Quality = d(.mp3Quality, mp3Quality)
    }

    /// Output frame size, frame rate and frame duration for a recording.
    func output(for info: (size: CGSize, fps: Double, frameDuration: CMTime)) -> (size: CGSize, fps: Double, frameDuration: CMTime) {
        let size = resolution.outputSize(for: info.size)
        if limitFrameRate && info.fps > 31 && info.frameDuration.isValid && info.frameDuration.seconds > 0 {
            return (size, info.fps / 2, CMTimeMultiply(info.frameDuration, multiplier: 2))
        }
        return (size, info.fps, info.frameDuration)
    }
}

// MARK: - Project

struct Project: Codable, Equatable {
    var version = 1
    var sourcePath: String = ""
    var trimStart: Double = 0
    var trimEnd: Double?           // nil = end of recording
    var cuts: [TimeSpan] = []
    var grade = VideoGrade()
    var audio = AudioSettings()
    var titles: [TitleOverlay] = []
    var export = ExportSettings()
    /// Which Picture and Audio sections are switched on (for before/after).
    var sections = SectionSwitches()
    /// Logo bumper added after the end of the sermon (video exports only).
    var outro: OutroBumper?
}

extension Project {
    /// Tolerant decoding: anything missing from an older project file falls
    /// back to its default instead of failing to open.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func d<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        version = d(.version, version)
        sourcePath = d(.sourcePath, sourcePath)
        trimStart = d(.trimStart, trimStart)
        trimEnd = (try? c.decodeIfPresent(Double.self, forKey: .trimEnd)) ?? nil
        cuts = d(.cuts, cuts)
        grade = d(.grade, grade)
        audio = d(.audio, audio)
        titles = d(.titles, titles)
        export = d(.export, export)
        sections = d(.sections, sections)
        outro = (try? c.decodeIfPresent(OutroBumper.self, forKey: .outro)) ?? nil
    }

    /// The picture settings actually applied: switched-off sections count as untouched.
    var effectiveGrade: VideoGrade {
        var g = grade
        let n = VideoGrade(), s = sections
        if !s.whiteBalance { g.whiteBalance = n.whiteBalance }
        if !s.light {
            g.exposure = n.exposure; g.brightness = n.brightness; g.contrast = n.contrast
            g.highlights = n.highlights; g.shadows = n.shadows; g.blacks = n.blacks
        }
        if !s.color {
            g.temperature = n.temperature; g.tint = n.tint; g.saturation = n.saturation; g.vibrance = n.vibrance
        }
        if !s.wheels { g.lift = n.lift; g.gamma = n.gamma; g.gain = n.gain }
        if !s.detail { g.denoise = n.denoise; g.sharpen = n.sharpen }
        if !s.lut { g.lutPath = nil }
        return g
    }

    /// The sound settings actually applied: switched-off sections pass the audio untouched.
    var effectiveAudio: AudioSettings {
        var a = audio
        let s = sections
        if !s.source { a.channelMode = .stereo }
        if !s.cleanup {
            a.lowCutEnabled = false
            a.noiseReduction = 0; a.deReverb = 0
            a.voiceIsolationAmount = 0; a.voiceIsolation = false
            a.gateEnabled = false
        }
        if !s.tone { a.warmth = 0; a.mudCut = 0; a.presence = 0; a.air = 0 }
        if !s.dynamics { a.levelerEnabled = false; a.limiterEnabled = false; a.limiterGain = 0 }
        if !s.plugins { for i in a.plugins.indices { a.plugins[i].bypassed = true } }
        return a
    }
}

/// On/off switch for each Picture and Audio section. A switched-off section
/// keeps its settings; it just isn't applied, in the preview or the export.
struct SectionSwitches: Codable, Equatable {
    // Picture
    var whiteBalance = true
    var light = true
    var color = true
    var wheels = true
    var detail = true
    var lut = true
    // Audio
    var source = true
    var cleanup = true
    var tone = true
    var dynamics = true
    var plugins = true

    init() {}

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func d(_ key: CodingKeys, _ fallback: Bool) -> Bool {
            (try? c.decodeIfPresent(Bool.self, forKey: key)) ?? fallback
        }
        whiteBalance = d(.whiteBalance, whiteBalance); light = d(.light, light); color = d(.color, color)
        wheels = d(.wheels, wheels); detail = d(.detail, detail); lut = d(.lut, lut)
        source = d(.source, source); cleanup = d(.cleanup, cleanup); tone = d(.tone, tone)
        dynamics = d(.dynamics, dynamics); plugins = d(.plugins, plugins)
    }
}

/// Look + sound that can be saved and re-applied every week.
struct StylePreset: Codable, Equatable {
    var name: String
    var grade: VideoGrade
    var audio: AudioSettings
}
