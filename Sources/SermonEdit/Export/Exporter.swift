import AVFoundation
import CoreImage
import VideoToolbox

/// Everything an export needs, captured at the moment "Export" is pressed.
struct ExportJob {
    var info: SourceInfo
    var project: Project
    var extractedAudioURL: URL?
    var renderer: FrameRenderer
    /// Fresh plugin instances (already loaded with the current settings), in order.
    var plugins: [AVAudioUnit]
    var videoURL: URL?
    var audioOnlyURL: URL?
}

enum Exporter {
    typealias Report = (_ phase: String, _ progress: Double) -> Void
    /// A small picture of the frame just rendered, and its time in the export (about once a second).
    typealias Preview = (_ frame: CGImage, _ time: Double) -> Void

    static func run(_ job: ExportJob, cancel: CancelFlag, report: @escaping Report,
                    preview: @escaping Preview = { _, _ in }) async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("SermonEdit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let timeMap = EditMath.timeMap(duration: job.info.duration, trimStart: job.project.trimStart,
                                       trimEnd: job.project.trimEnd, cuts: job.project.cuts)
        guard timeMap.outputDuration > 0.1 else {
            throw NSError(domain: "SermonEdit", code: 30, userInfo: [NSLocalizedDescriptionKey: "Nothing to export — the trim/cuts remove the whole video."])
        }
        let settings = job.project.export

        // 1. Audio: clean-up, tone, plugins, final limiter, then measure loudness.
        var processedForVideo: URL?
        var processedForAudioOnly: URL?
        if let audioURL = job.extractedAudioURL {
            let (pass1, loudness) = try processAudio(job: job, source: audioURL, timeMap: timeMap, tmp: tmp, cancel: cancel, report: report)
            if job.videoURL != nil {
                processedForVideo = try finalizeLoudness(pass1, measured: loudness, target: settings.videoLoudness,
                                                         ceiling: job.project.audio.limiterCeiling,
                                                         out: tmp.appendingPathComponent("video-audio.caf"),
                                                         cancel: cancel, report: report)
            }
            if job.audioOnlyURL != nil {
                processedForAudioOnly = try finalizeLoudness(pass1, measured: loudness, target: settings.audioOnlyLoudness,
                                                             ceiling: job.project.audio.limiterCeiling,
                                                             out: tmp.appendingPathComponent("audio-only.caf"),
                                                             cancel: cancel, report: report)
            }
        }

        // 2. Video
        if let videoURL = job.videoURL {
            try await writeVideo(job: job, timeMap: timeMap, audio: processedForVideo, to: videoURL, cancel: cancel,
                                 report: report, preview: preview)
        }

        // 3. Audio only (podcast)
        if let audioOnlyURL = job.audioOnlyURL, let processed = processedForAudioOnly {
            if audioOnlyURL.pathExtension.lowercased() == "mp3" {
                try encodeMP3(from: processed, to: audioOnlyURL, quality: settings.mp3Quality,
                              title: job.info.asset.url.deletingPathExtension().lastPathComponent,
                              cancel: cancel, report: report)
            } else {
                try encodeAudioOnly(from: processed, to: audioOnlyURL, cancel: cancel, report: report)
            }
        }
    }

    // MARK: Audio

    private static func processAudio(job: ExportJob, source: URL, timeMap: TimeMap, tmp: URL,
                                     cancel: CancelFlag, report: @escaping Report) throws -> (URL, Double?) {
        let reader = try AudioSourceReader(url: source, channelMode: job.project.audio.channelMode)
        let sr = reader.sampleRate
        let provider = SegmentProvider(reader: reader, timeMap: timeMap)

        let builtIns = BuiltInEffects()
        builtIns.apply(job.project.audio)
        let effects: [AVAudioNode] = builtIns.nodes + job.plugins + [builtIns.limiter]

        let url = tmp.appendingPathComponent("pass1.caf")
        let meter = LoudnessMeter(sampleRate: sr)
        do {
            let file = try AVAudioFile(forWriting: url, settings: floatFileSettings(sampleRate: sr),
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            try OfflineAudioRenderer.render(provider: provider, effects: effects, sampleRate: sr, cancel: cancel,
                                            progress: { report("Processing audio", $0) }) { buf in
                try file.write(from: buf)
                if let ch = buf.floatChannelData {
                    meter.process(channels: [UnsafePointer(ch[0]), UnsafePointer(ch[1])], frameCount: Int(buf.frameLength))
                }
            }
        } // file closed here
        return (url, meter.integratedLoudness)
    }

    /// Fine-tunes the level to a loudness target. With "As set in the Limiter"
    /// the audio is kept exactly as the Limiter made it (what you heard).
    private static func finalizeLoudness(_ pass1: URL, measured: Double?, target: LoudnessTarget, ceiling: Double,
                                         out: URL, cancel: CancelFlag, report: @escaping Report) throws -> URL {
        guard let t = target.lufs else { return pass1 }
        let gainDB = min(max(measured.map { t - $0 } ?? 0, -30), 24)
        if abs(gainDB) < 0.05 { return pass1 }       // already on target

        // The same true-peak limiter, so peaks still stay under the ceiling.
        _ = CustomUnits.register
        let limiter = AVAudioUnitEffect(audioComponentDescription: CustomUnits.limiter)
        CustomUnits.setParameter(limiter, 0, gainDB)
        CustomUnits.setParameter(limiter, 1, min(max(ceiling, -6), 0))
        CustomUnits.setParameter(limiter, 2, 1)

        let provider = try FileProvider(url: pass1, gain: 1)
        let sr = try AVAudioFile(forReading: pass1).processingFormat.sampleRate
        do {
            let file = try AVAudioFile(forWriting: out, settings: floatFileSettings(sampleRate: sr),
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            try OfflineAudioRenderer.render(provider: provider, effects: [limiter], sampleRate: sr,
                                            cancel: cancel, progress: { report("Setting loudness", $0) }) { buf in
                try file.write(from: buf)
            }
        }
        return out
    }

    private static func floatFileSettings(sampleRate: Double) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: true,
            AVLinearPCMIsBigEndianKey: false,
        ]
    }

    private static func encodeAudioOnly(from processed: URL, to url: URL, cancel: CancelFlag, report: @escaping Report) throws {
        try? FileManager.default.removeItem(at: url)
        let input = try AVAudioFile(forReading: processed)
        let sr = input.processingFormat.sampleRate
        let isWAV = url.pathExtension.lowercased() == "wav"
        let settings: [String: Any] = isWAV ? [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sr,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ] : [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sr,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
        ]
        do {
            let output = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buf = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 32768)!
            while input.framePosition < input.length {
                if cancel.isCancelled { throw CancellationError() }
                try input.read(into: buf)
                if buf.frameLength == 0 { break }
                try output.write(from: buf)
                report("Saving audio file", Double(input.framePosition) / Double(max(input.length, 1)))
            }
        }
    }

    private static func encodeMP3(from processed: URL, to url: URL, quality: MP3Quality, title: String,
                                  cancel: CancelFlag, report: @escaping Report) throws {
        try? FileManager.default.removeItem(at: url)
        let input = try AVAudioFile(forReading: processed)
        do {
            let encoder = try MP3Encoder(url: url, sampleRate: input.processingFormat.sampleRate,
                                         bitrate: quality.bitrate, mono: quality.mono, title: title)
            let buf = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 32768)!
            while input.framePosition < input.length {
                if cancel.isCancelled {
                    try? FileManager.default.removeItem(at: url)
                    throw CancellationError()
                }
                try input.read(into: buf)
                if buf.frameLength == 0 { break }
                try encoder.encode(buf)
                report("Saving MP3", Double(input.framePosition) / Double(max(input.length, 1)))
            }
            try encoder.finish()
        }
    }

    // MARK: Video

    private static func writeVideo(job: ExportJob, timeMap: TimeMap, audio: URL?, to url: URL,
                                   cancel: CancelFlag, report: @escaping Report, preview: @escaping Preview) async throws {
        try? FileManager.default.removeItem(at: url)
        let settings = job.project.export
        let out = settings.output(for: (job.info.naturalSize, job.info.frameRate, job.info.minFrameDuration))
        let (comp, videoComposition) = try CompositionBuilder.exportComposition(for: job.info, timeMap: timeMap, renderer: job.renderer,
                                                                                renderSize: out.size, frameDuration: out.frameDuration)
        // Outro bumper: frames drawn after the last frame of the sermon.
        var outroSource: OutroFrameSource?
        if let b = job.project.outro {
            guard b.imageExists, let logo = CIImage(contentsOf: b.imageURL) else {
                throw exportError("The outro image for “\(b.name)” can’t be found. Choose it again in the Outro tab, or remove the outro.")
            }
            outroSource = try OutroFrameSource(bumper: b, logo: logo, size: out.size,
                                               frameDuration: out.frameDuration, start: comp.duration)
        }
        let totalSeconds = max(comp.duration.seconds + (outroSource?.seconds ?? 0), 0.001)

        // Reader: graded frames
        let videoReader = try AVAssetReader(asset: comp)
        let videoOut = AVAssetReaderVideoCompositionOutput(
            videoTracks: comp.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange])
        videoOut.videoComposition = videoComposition
        videoOut.alwaysCopiesSampleData = false
        videoReader.add(videoOut)

        // Reader: processed audio
        var audioReader: AVAssetReader?
        var audioOut: AVAssetReaderTrackOutput?
        var sampleRate = 48_000.0
        if let audio {
            let asset = AVURLAsset(url: audio)
            if let track = try await asset.loadTracks(withMediaType: .audio).first {
                sampleRate = try AVAudioFile(forReading: audio).processingFormat.sampleRate
                let r = try AVAssetReader(asset: asset)
                let o = AVAssetReaderTrackOutput(track: track, outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsFloatKey: true,
                    AVLinearPCMIsNonInterleaved: false,
                    AVLinearPCMIsBigEndianKey: false,
                ])
                r.add(o)
                audioReader = r
                audioOut = o
            }
        }

        let writer = try AVAssetWriter(outputURL: url, fileType: settings.format == .prores ? .mov : .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let videoIn = AVAssetWriterInput(mediaType: .video,
                                         outputSettings: videoSettings(format: settings.format, quality: settings.quality,
                                                                       size: out.size, fps: out.fps))
        videoIn.expectsMediaDataInRealTime = false
        writer.add(videoIn)

        var audioIn: AVAssetWriterInput?
        if audioOut != nil {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings(format: settings.format, quality: settings.quality,
                                                                                       sampleRate: sampleRate))
            a.expectsMediaDataInRealTime = false
            writer.add(a)
            audioIn = a
        }

        guard writer.startWriting() else { throw writer.error ?? exportError("Could not start writing the file.") }
        guard videoReader.startReading() else { throw videoReader.error ?? exportError("Could not read the video.") }
        if let audioReader, !audioReader.startReading() { throw audioReader.error ?? exportError("Could not read the audio.") }
        writer.startSession(atSourceTime: .zero)

        let videoQueue = DispatchQueue(label: "SermonEdit.export.video")
        let audioQueue = DispatchQueue(label: "SermonEdit.export.audio")

        let videoSamples = SampleSequence(reader: videoOut, then: outroSource)
        let throttle = PreviewThrottle()
        async let videoDone: Void = pump(videoIn, next: videoSamples.next, queue: videoQueue, cancel: cancel) { t, sample in
            report("Rendering video", min(1, t / totalSeconds))
            if throttle.due(), let pb = CMSampleBufferGetImageBuffer(sample), let img = FrameRenderer.thumbnail(of: pb, width: 640) {
                preview(img, t)
            }
        }
        if let audioIn, let audioOut {
            async let audioDone: Void = pump(audioIn, next: { audioOut.copyNextSampleBuffer() }, queue: audioQueue, cancel: cancel) { _, _ in }
            _ = await (videoDone, audioDone)
        } else {
            await videoDone
        }

        if cancel.isCancelled {
            writer.cancelWriting()
            videoReader.cancelReading()
            audioReader?.cancelReading()
            try? FileManager.default.removeItem(at: url)
            throw CancellationError()
        }
        if videoReader.status == .failed {
            writer.cancelWriting()
            throw videoReader.error ?? exportError("Reading the video failed.")
        }
        report("Finishing", 1)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            writer.finishWriting { c.resume() }
        }
        if writer.status != .completed {
            throw writer.error ?? exportError("Writing the video failed.")
        }
    }

    private static func pump(_ input: AVAssetWriterInput, next: @escaping () -> CMSampleBuffer?, queue: DispatchQueue,
                             cancel: CancelFlag, onTime: @escaping (Double, CMSampleBuffer) -> Void) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            var finished = false
            input.requestMediaDataWhenReady(on: queue) {
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    if cancel.isCancelled {
                        finished = true; input.markAsFinished(); cont.resume(); return
                    }
                    guard let sample = next() else {
                        finished = true; input.markAsFinished(); cont.resume(); return
                    }
                    let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                    if !input.append(sample) {
                        finished = true; input.markAsFinished(); cont.resume(); return
                    }
                    if t.isFinite { onTime(t, sample) }
                }
            }
        }
    }

    static func videoBitrate(format: ExportFormat, quality: ExportQuality, size: CGSize, fps: Double) -> Int {
        // Bits per pixel per frame. High and Maximum are generous so dark church
        // footage doesn't block up. Small suits a mostly still camera on a speaker:
        // YouTube re-encodes every upload anyway, so it never needs more than this.
        let bpp: Double
        switch (format, quality) {
        case (.h264, .small): bpp = 0.09
        case (.h264, .high): bpp = 0.26
        case (.h264, .maximum): bpp = 0.40
        case (_, .small): bpp = 0.055
        case (_, .high): bpp = 0.18
        case (_, .maximum): bpp = 0.28
        }
        let pixels = max(Double(size.width * size.height), 1)
        // Smaller frames need a little more per pixel to look as clean (and big ones a little less).
        let sizeFactor = quality == .small ? min(1.5, max(0.75, pow(1920.0 * 1080 / pixels, 0.25))) : 1
        let effectiveFPS = fps <= 30 ? max(fps, 24) : 30 + (fps - 30) * 0.5
        return Int(pixels * effectiveFPS * bpp * sizeFactor)
    }

    /// AAC bitrate of the soundtrack in a video export.
    static func audioBitrate(quality: ExportQuality) -> Int { quality == .small ? 160_000 : 320_000 }

    static func videoSettings(format: ExportFormat, quality: ExportQuality, size: CGSize, fps: Double) -> [String: Any] {
        let color: [String: Any] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ]
        var s: [String: Any] = [
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: color,
        ]
        let bitrate = videoBitrate(format: format, quality: quality, size: size, fps: fps)
        switch format {
        case .hevc10:
            s[AVVideoCodecKey] = AVVideoCodecType.hevc
            s[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
                AVVideoExpectedSourceFrameRateKey: Int(fps.rounded()),
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoAllowFrameReorderingKey: true,
            ] as [String: Any]
        case .h264:
            s[AVVideoCodecKey] = AVVideoCodecType.h264
            s[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC,
                AVVideoExpectedSourceFrameRateKey: Int(fps.rounded()),
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoAllowFrameReorderingKey: true,
            ] as [String: Any]
        case .prores:
            s[AVVideoCodecKey] = AVVideoCodecType.proRes422HQ
        }
        return s
    }

    static func audioSettings(format: ExportFormat, quality: ExportQuality, sampleRate: Double) -> [String: Any] {
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        let layoutData = Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
        if format == .prores {
            return [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 2,
                AVChannelLayoutKey: layoutData,
                AVLinearPCMBitDepthKey: 24,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
        }
        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVChannelLayoutKey: layoutData,
            AVEncoderBitRateKey: audioBitrate(quality: quality),
        ]
    }

    private static func exportError(_ msg: String) -> NSError {
        NSError(domain: "SermonEdit", code: 40, userInfo: [NSLocalizedDescriptionKey: msg])
    }
}


/// Video samples for the writer: the graded sermon, then the outro bumper.
/// Used only from the writer's video queue.
private final class SampleSequence: @unchecked Sendable {
    private let reader: AVAssetReaderOutput
    private let outro: OutroFrameSource?
    private var readerDone = false

    init(reader: AVAssetReaderOutput, then outro: OutroFrameSource?) {
        self.reader = reader
        self.outro = outro
    }

    func next() -> CMSampleBuffer? {
        if !readerDone {
            if let s = reader.copyNextSampleBuffer() { return s }
            readerDone = true
        }
        return outro?.next()
    }
}

/// Draws the outro bumper frame by frame, timed to follow the sermon.
final class OutroFrameSource: @unchecked Sendable {
    let bumper: OutroBumper
    let logo: CIImage
    let frameDuration: CMTime
    let start: CMTime
    let count: Int
    private var index = 0
    private let pool: CVPixelBufferPool

    var seconds: Double { Double(count) * frameDuration.seconds }

    init(bumper: OutroBumper, logo: CIImage, size: CGSize, frameDuration: CMTime, start: CMTime) throws {
        self.bumper = bumper
        self.logo = logo
        self.frameDuration = frameDuration
        self.start = start
        count = max(1, Int((bumper.duration / max(frameDuration.seconds, 0.001)).rounded()))
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        var p: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &p)
        guard let p else {
            throw NSError(domain: "SermonEdit", code: 41, userInfo: [NSLocalizedDescriptionKey: "Could not prepare the outro frames."])
        }
        pool = p
    }

    func next() -> CMSampleBuffer? {
        guard index < count else { return nil }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        guard let pb else { return nil }
        FrameRenderer.renderOutro(bumper, logo: logo, at: Double(index) * frameDuration.seconds, into: pb)
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: frameDuration,
                                        presentationTimeStamp: start + CMTimeMultiply(frameDuration, multiplier: Int32(index)),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        index += 1
        return sample
    }
}

/// Lets a live preview frame through about once a second.
private final class PreviewThrottle: @unchecked Sendable {
    private var last = Date.distantPast
    func due() -> Bool {
        let now = Date()
        guard now.timeIntervalSince(last) >= 1 else { return false }
        last = now
        return true
    }
}
