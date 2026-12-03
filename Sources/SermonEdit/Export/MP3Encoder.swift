import AVFoundation
import CLame

/// Writes an MP3 file with the bundled LAME encoder.
final class MP3Encoder {
    enum EncoderError: LocalizedError {
        case setupFailed
        case encodeFailed(Int32)
        var errorDescription: String? {
            switch self {
            case .setupFailed: return "The MP3 encoder could not be set up."
            case .encodeFailed(let code): return "MP3 encoding failed (code \(code))."
            }
        }
    }

    private let lame: OpaquePointer
    private let handle: FileHandle
    private var mp3Buffer: [UInt8]

    /// - Parameters:
    ///   - bitrate: kbps, constant bitrate (e.g. 128, 160, 192).
    ///   - mono: encode a single channel (smaller files; fine for speech).
    init(url: URL, sampleRate: Double, bitrate: Int, mono: Bool, title: String?) throws {
        guard let l = lame_init() else { throw EncoderError.setupFailed }
        lame = l
        lame_set_in_samplerate(l, Int32(sampleRate))
        lame_set_out_samplerate(l, Int32(sampleRate))
        lame_set_num_channels(l, 2)                 // we always feed stereo…
        lame_set_mode(l, mono ? MONO : JOINT_STEREO) // …LAME downmixes for mono
        lame_set_brate(l, Int32(bitrate))
        lame_set_quality(l, 2)                      // 2 = high quality, still fast
        lame_set_bWriteVbrTag(l, 0)                 // constant bitrate: no Xing header needed
        if let title, !title.isEmpty {
            id3tag_init(l)
            id3tag_add_v2(l)
            id3tag_set_title(l, title)
        }
        guard lame_init_params(l) >= 0 else {
            lame_close(l)
            throw EncoderError.setupFailed
        }

        FileManager.default.createFile(atPath: url.path, contents: nil)
        do {
            handle = try FileHandle(forWritingTo: url)
        } catch {
            lame_close(l)
            throw error
        }
        mp3Buffer = [UInt8](repeating: 0, count: 8192)
    }

    deinit {
        lame_close(lame)
        try? handle.close()
    }

    /// Encodes a non-interleaved float stereo buffer (samples in -1…1).
    func encode(_ buffer: AVAudioPCMBuffer) throws {
        guard let ch = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let frames = Int(buffer.frameLength)
        let left = ch[0]
        let right = buffer.format.channelCount > 1 ? ch[1] : ch[0]
        // Worst case from the LAME docs: 1.25 * samples + 7200 bytes.
        let needed = frames + frames / 4 + 7200
        if mp3Buffer.count < needed { mp3Buffer = [UInt8](repeating: 0, count: needed) }
        let capacity = Int32(mp3Buffer.count)
        let written = mp3Buffer.withUnsafeMutableBufferPointer { out in
            lame_encode_buffer_ieee_float(lame, left, right, Int32(frames), out.baseAddress, capacity)
        }
        guard written >= 0 else { throw EncoderError.encodeFailed(written) }
        if written > 0 { try handle.write(contentsOf: mp3Buffer.prefix(Int(written))) }
    }

    /// Flushes the last frames and closes the file.
    func finish() throws {
        let capacity = Int32(mp3Buffer.count)
        let written = mp3Buffer.withUnsafeMutableBufferPointer { out in
            lame_encode_flush(lame, out.baseAddress, capacity)
        }
        guard written >= 0 else { throw EncoderError.encodeFailed(written) }
        if written > 0 { try handle.write(contentsOf: mp3Buffer.prefix(Int(written))) }
        try handle.synchronize()
    }
}
