import Foundation

/// One kept piece of the source, and where it lands in the exported video.
struct Segment: Equatable {
    var sourceStart: Double
    var outputStart: Double
    var duration: Double

    var sourceEnd: Double { sourceStart + duration }
    var outputEnd: Double { outputStart + duration }
}

/// Maps exported-video time back to the original recording.
struct TimeMap: Equatable {
    var segments: [Segment]

    static func identity(duration: Double) -> TimeMap {
        TimeMap(segments: [Segment(sourceStart: 0, outputStart: 0, duration: duration)])
    }

    var outputDuration: Double { segments.last?.outputEnd ?? 0 }

    func sourceTime(forOutput t: Double) -> Double {
        guard let first = segments.first else { return t }
        if t <= first.outputStart { return first.sourceStart }
        for s in segments where t < s.outputEnd {
            return s.sourceStart + (t - s.outputStart)
        }
        let last = segments[segments.count - 1]
        return last.sourceEnd
    }

    func outputTime(forSource t: Double) -> Double? {
        for s in segments where t >= s.sourceStart && t < s.sourceEnd {
            return s.outputStart + (t - s.sourceStart)
        }
        return nil
    }
}

enum EditMath {
    /// Merges overlapping/adjacent cut spans and clamps them to 0...duration.
    static func normalizedCuts(_ cuts: [TimeSpan], duration: Double) -> [TimeSpan] {
        let clamped = cuts
            .map { TimeSpan(id: $0.id, start: max(0, min($0.start, $0.end)), end: min(duration, max($0.start, $0.end))) }
            .filter { $0.duration > 0.001 }
            .sorted { $0.start < $1.start }
        var merged: [TimeSpan] = []
        for c in clamped {
            if var last = merged.last, c.start <= last.end + 0.0005 {
                last.end = max(last.end, c.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(c)
            }
        }
        return merged
    }

    /// The parts of the recording that end up in the export, in order.
    static func keptSpans(duration: Double, trimStart: Double, trimEnd: Double?, cuts: [TimeSpan]) -> [(start: Double, end: Double)] {
        let inPoint = max(0, min(trimStart, duration))
        let outPoint = max(inPoint, min(trimEnd ?? duration, duration))
        var result: [(Double, Double)] = []
        var cursor = inPoint
        for c in normalizedCuts(cuts, duration: duration) {
            if c.end <= cursor { continue }
            if c.start >= outPoint { break }
            if c.start > cursor { result.append((cursor, c.start)) }
            cursor = max(cursor, c.end)
        }
        if outPoint > cursor { result.append((cursor, outPoint)) }
        return result.filter { $0.1 - $0.0 > 0.01 }
    }

    static func timeMap(duration: Double, trimStart: Double, trimEnd: Double?, cuts: [TimeSpan]) -> TimeMap {
        var out = 0.0
        var segs: [Segment] = []
        for k in keptSpans(duration: duration, trimStart: trimStart, trimEnd: trimEnd, cuts: cuts) {
            let d = k.end - k.start
            segs.append(Segment(sourceStart: k.start, outputStart: out, duration: d))
            out += d
        }
        return TimeMap(segments: segs)
    }

    /// During playback: if `t` falls in a removed region, where should playback jump to?
    /// Returns nil when `t` is in a kept region, `.infinity` when past the end.
    static func skipTarget(for t: Double, duration: Double, trimStart: Double, trimEnd: Double?, cuts: [TimeSpan]) -> Double? {
        let spans = keptSpans(duration: duration, trimStart: trimStart, trimEnd: trimEnd, cuts: cuts)
        for s in spans {
            if t < s.start - 0.02 { return s.start }
            if t < s.end { return nil }
        }
        return .infinity
    }

    /// Broadcast-style timecode HH:MM:SS:FF.
    static func timecode(_ seconds: Double, fps: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00:00:00" }
        let rate = max(1, Int(fps.rounded()))
        let totalFrames = Int((seconds * Double(rate)).rounded(.down))
        let f = totalFrames % rate
        let s = (totalFrames / rate) % 60
        let m = (totalFrames / rate / 60) % 60
        let h = totalFrames / rate / 3600
        return String(format: "%02d:%02d:%02d:%02d", h, m, s, f)
    }

    static func formatTime(_ seconds: Double, showFrames: Bool = false, fps: Double = 30) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "--:--" }
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        var str = h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
        if showFrames {
            let f = Int((seconds - Double(total)) * fps)
            str += String(format: ".%02d", f)
        }
        return str
    }
}
