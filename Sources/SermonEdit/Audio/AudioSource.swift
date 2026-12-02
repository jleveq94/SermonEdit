import AVFoundation

extension AVAudioPCMBuffer {
    static func silence(format: AVAudioFormat, frames: AVAudioFrameCount) -> AVAudioPCMBuffer {
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(frames, 1))!
        b.frameLength = frames
        if let ch = b.floatChannelData {
            for c in 0..<Int(format.channelCount) {
                ch[c].update(repeating: 0, count: Int(frames))
            }
        }
        return b
    }

    /// Copy of `count` frames starting at `offset` (non-interleaved float only).
    func slice(from offset: AVAudioFrameCount, count: AVAudioFrameCount) -> AVAudioPCMBuffer {
        let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(count, 1))!
        out.frameLength = count
        if let src = floatChannelData, let dst = out.floatChannelData {
            for c in 0..<Int(format.channelCount) {
                dst[c].update(from: src[c].advanced(by: Int(offset)), count: Int(count))
            }
        }
        return out
    }

    func scale(by gain: Float) {
        guard gain != 1, let ch = floatChannelData else { return }
        for c in 0..<Int(format.channelCount) {
            let p = ch[c]
            for i in 0..<Int(frameLength) { p[i] *= gain }
        }
    }
}

/// Reads the extracted sermon audio as stereo float, applying the channel fix
/// (e.g. "soundboard is only on the left channel").
final class AudioSourceReader {
    let file: AVAudioFile
    let sampleRate: Double
    let length: AVAudioFramePosition
    let outputFormat: AVAudioFormat
    var channelMode: ChannelMode
    private let scratch: AVAudioPCMBuffer

    init(url: URL, channelMode: ChannelMode) throws {
        file = try AVAudioFile(forReading: url)
        sampleRate = file.processingFormat.sampleRate
        length = file.length
        outputFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        scratch = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16384)!
        self.channelMode = channelMode
    }

    /// Reads up to `frames` frames at `position`. Returns nil at end of file.
    func read(at position: AVAudioFramePosition, frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        guard position < length, frames > 0 else { return nil }
        let want = AVAudioFrameCount(min(AVAudioFramePosition(frames), length - position))
        let out = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: want)!
        guard let dst = out.floatChannelData else { return nil }
        let srcChannels = Int(file.processingFormat.channelCount)

        file.framePosition = position
        var written: AVAudioFrameCount = 0
        while written < want {
            let n = min(scratch.frameCapacity, want - written)
            try file.read(into: scratch, frameCount: n)
            let got = scratch.frameLength
            if got == 0 { break }
            guard let src = scratch.floatChannelData else { break }
            let left = src[0]
            let right = srcChannels > 1 ? src[1] : src[0]
            let l = dst[0].advanced(by: Int(written))
            let r = dst[1].advanced(by: Int(written))
            for i in 0..<Int(got) {
                switch channelMode {
                case .stereo:
                    l[i] = left[i]; r[i] = right[i]
                case .leftOnly:
                    l[i] = left[i]; r[i] = left[i]
                case .rightOnly:
                    l[i] = right[i]; r[i] = right[i]
                case .monoMix:
                    let m = (left[i] + right[i]) * 0.5
                    l[i] = m; r[i] = m
                }
            }
            written += got
        }
        guard written > 0 else { return nil }
        out.frameLength = written
        return out
    }
}

/// Decodes the video file's audio to a lossless 24-bit CAF once, so preview
/// and export can read it quickly and sample-accurately.
enum AudioExtractor {
    static func extract(from info: SourceInfo, to url: URL, progress: @escaping (Double) -> Void) async throws {
        guard let track = info.audioTrack else { return }
        let descs = try await track.load(.formatDescriptions)
        var sampleRate = 48_000.0
        var channels: AVAudioChannelCount = 2
        if let d = descs.first, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(d)?.pointee {
            if asbd.mSampleRate > 0 { sampleRate = asbd.mSampleRate }
            channels = asbd.mChannelsPerFrame == 1 ? 1 : 2
        }

        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = channels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
        let layoutData = Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)

        let reader = try AVAssetReader(asset: info.asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVChannelLayoutKey: layoutData,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? NSError(domain: "SermonEdit", code: 10, userInfo: [NSLocalizedDescriptionKey: "Could not read audio."])
        }

        try? FileManager.default.removeItem(at: url)
        let pcmFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels, interleaved: true)!
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: true)

        var framesWritten: AVAudioFramePosition = 0
        var lastReport = 0.0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let n = CMSampleBufferGetNumSamples(sample)
            guard n > 0 else { continue }

            // Keep audio aligned with the video if the track starts late.
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if pts.isFinite {
                let expected = AVAudioFramePosition((pts * sampleRate).rounded())
                let gap = expected - framesWritten
                if gap > 0 && gap < AVAudioFramePosition(sampleRate * 10) {
                    try file.write(from: AVAudioPCMBuffer.interleavedSilence(format: pcmFormat, frames: AVAudioFrameCount(gap)))
                    framesWritten += gap
                }
            }

            guard let buffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(n)) else { continue }
            buffer.frameLength = AVAudioFrameCount(n)
            let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(n), into: buffer.mutableAudioBufferList)
            guard status == noErr else { continue }
            try file.write(from: buffer)
            framesWritten += AVAudioFramePosition(n)

            let p = min(1, Double(framesWritten) / sampleRate / max(info.duration, 0.001))
            if p - lastReport > 0.01 { lastReport = p; progress(p) }
        }
        if reader.status == .failed {
            throw reader.error ?? NSError(domain: "SermonEdit", code: 11, userInfo: [NSLocalizedDescriptionKey: "Audio decode failed."])
        }
        progress(1)
    }
}

extension AVAudioPCMBuffer {
    static func interleavedSilence(format: AVAudioFormat, frames: AVAudioFrameCount) -> AVAudioPCMBuffer {
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(frames, 1))!
        b.frameLength = frames
        let abl = UnsafeMutableAudioBufferListPointer(b.mutableAudioBufferList)
        for buf in abl {
            if let data = buf.mData { memset(data, 0, Int(buf.mDataByteSize)) }
        }
        return b
    }
}
