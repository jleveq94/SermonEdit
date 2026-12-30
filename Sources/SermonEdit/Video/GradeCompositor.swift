import AVFoundation
import CoreImage
import CoreVideo

/// Instruction carrying the renderer and the output→source time map.
final class GradeInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing: Bool = false
    let containsTweening: Bool = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid

    let sourceTrackID: CMPersistentTrackID
    let renderer: FrameRenderer
    let timeMap: TimeMap

    init(timeRange: CMTimeRange, sourceTrackID: CMPersistentTrackID, renderer: FrameRenderer, timeMap: TimeMap) {
        self.timeRange = timeRange
        self.sourceTrackID = sourceTrackID
        self.renderer = renderer
        self.timeMap = timeMap
        self.requiredSourceTrackIDs = [NSNumber(value: sourceTrackID)]
        super.init()
    }
}

/// Custom compositor so we control the pixel formats (10-bit in, 10-bit out)
/// and the Core Image context (half-float working space).
final class GradeCompositor: NSObject, AVVideoCompositing {
    private let queue = DispatchQueue(label: "SermonEdit.compositor", qos: .userInitiated)

    var sourcePixelBufferAttributes: [String: Any]? {
        [
            kCVPixelBufferPixelFormatTypeKey as String: [
                NSNumber(value: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange),
                NSNumber(value: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                NSNumber(value: kCVPixelFormatType_32BGRA),
            ],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: Any] {
        [
            kCVPixelBufferPixelFormatTypeKey as String: [
                NSNumber(value: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange),
            ],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
    }

    var supportsWideColorSourceFrames: Bool { true }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async {
            autoreleasepool {
                guard let instruction = request.videoCompositionInstruction as? GradeInstruction,
                      let output = request.renderContext.newPixelBuffer()
                else {
                    request.finish(with: NSError(domain: "SermonEdit", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not render frame"]))
                    return
                }
                guard let source = request.sourceFrame(byTrackID: instruction.sourceTrackID) else {
                    // e.g. audio runs a little longer than the video: show black.
                    FrameRenderer.renderBlack(into: output)
                    request.finish(withComposedVideoFrame: output)
                    return
                }
                let t = instruction.timeMap.sourceTime(forOutput: request.compositionTime.seconds)
                instruction.renderer.render(source: source, into: output, sourceTime: t)
                request.finish(withComposedVideoFrame: output)
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        // Requests are short; let queued ones drain.
        queue.sync {}
    }
}

/// Information about the source video we need everywhere.
struct SourceInfo {
    var asset: AVURLAsset
    var duration: Double
    var durationTime: CMTime
    var videoTrack: AVAssetTrack?
    var audioTrack: AVAssetTrack?
    var naturalSize: CGSize
    var frameRate: Double
    var minFrameDuration: CMTime

    static func load(url: URL) async throws -> SourceInfo {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let durationTime = try await asset.load(.duration)
        let duration = durationTime.seconds
        let video = try await asset.loadTracks(withMediaType: .video).first
        let audio = try await asset.loadTracks(withMediaType: .audio).first
        var size = CGSize(width: 1920, height: 1080)
        var fps = 30.0
        var frameDuration = CMTime(value: 1, timescale: 30)
        if let video {
            let (natural, transform, rate, minDur) = try await video.load(.naturalSize, .preferredTransform, .nominalFrameRate, .minFrameDuration)
            let r = CGRect(origin: .zero, size: natural).applying(transform)
            size = CGSize(width: abs(r.width), height: abs(r.height))
            if rate > 0 { fps = Double(rate) }
            if minDur.isValid, minDur.seconds > 0 { frameDuration = minDur } else { frameDuration = CMTime(seconds: 1 / fps, preferredTimescale: 60000) }
        }
        return SourceInfo(asset: asset, duration: duration, durationTime: durationTime, videoTrack: video, audioTrack: audio,
                          naturalSize: size, frameRate: fps, minFrameDuration: frameDuration)
    }
}

enum CompositionBuilder {
    /// Video composition for live preview of the untouched source.
    static func previewComposition(for info: SourceInfo, renderer: FrameRenderer) -> AVVideoComposition? {
        guard let track = info.videoTrack else { return nil }
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = GradeCompositor.self
        vc.frameDuration = info.minFrameDuration
        vc.renderSize = info.naturalSize
        vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        let range = CMTimeRange(start: .zero, duration: info.durationTime)
        vc.instructions = [GradeInstruction(timeRange: range, sourceTrackID: track.trackID, renderer: renderer,
                                            timeMap: .identity(duration: info.duration))]
        return vc
    }

    /// Composition containing only the kept parts of the video, plus a
    /// video composition that grades it with a frozen renderer.
    /// `renderSize` and `frameDuration` set the output resolution and frame rate
    /// (the renderer scales each frame down with a Lanczos filter).
    static func exportComposition(for info: SourceInfo, timeMap: TimeMap, renderer: FrameRenderer,
                                  renderSize: CGSize? = nil, frameDuration: CMTime? = nil) throws -> (AVMutableComposition, AVVideoComposition) {
        guard let srcTrack = info.videoTrack else {
            throw NSError(domain: "SermonEdit", code: 2, userInfo: [NSLocalizedDescriptionKey: "This file has no video track."])
        }
        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "SermonEdit", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not create composition."])
        }
        let ts: CMTimeScale = 90_000
        var cursor = CMTime.zero
        var actualSegments: [Segment] = []
        for seg in timeMap.segments {
            let start = CMTime(seconds: seg.sourceStart, preferredTimescale: ts)
            let dur = CMTime(seconds: seg.duration, preferredTimescale: ts)
            try vTrack.insertTimeRange(CMTimeRange(start: start, duration: dur), of: srcTrack, at: cursor)
            actualSegments.append(Segment(sourceStart: seg.sourceStart, outputStart: cursor.seconds, duration: dur.seconds))
            cursor = cursor + dur
        }

        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = GradeCompositor.self
        vc.frameDuration = frameDuration ?? info.minFrameDuration
        vc.renderSize = renderSize ?? info.naturalSize
        vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        vc.instructions = [GradeInstruction(timeRange: CMTimeRange(start: .zero, duration: comp.duration),
                                            sourceTrackID: vTrack.trackID, renderer: renderer,
                                            timeMap: TimeMap(segments: actualSegments))]
        return (comp, vc)
    }
}
