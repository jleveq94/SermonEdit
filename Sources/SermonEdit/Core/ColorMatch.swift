import CoreGraphics
import Foundation

// MARK: - Profile

/// A saved "how this speaker should look" target, created the first time you
/// run the Color Match wizard and re-used every week so skin tones match.
struct ColorMatchProfile: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var created = Date()
    /// Skin hue (vectorscope degrees) and saturation (chroma / luma) after
    /// white balance — what the white balance aims for next time.
    var skinAngle: Double
    var skinChroma: Double
    /// Face brightness (Rec.709 Y', 0...1) in the finished picture.
    var faceLuma: Double
    /// Face colour (Rec.709 Cb/Cr) in the finished picture, for the vectorscope target.
    var faceCb: Double?
    var faceCr: Double?
    /// The rest of the grade (contrast, saturation, wheels, LUT …). White
    /// balance and exposure are left neutral; they are worked out per video.
    var look: VideoGrade
}

// MARK: - Measurements

/// Colour of a patch of the finished picture, in display (Rec.709 Y'CbCr) terms.
struct SkinMeasure: Equatable {
    var luma: Double      // Y', 0...1  (×100 = IRE)
    var cb: Double
    var cr: Double

    /// From display-encoded R'G'B' (0...1).
    init(r: Double, g: Double, b: Double) {
        luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
        cb = (b - luma) / 1.8556
        cr = (r - luma) / 1.5748
    }

    var chroma: Double { (cb * cb + cr * cr).squareRoot() }
    var saturationRatio: Double { chroma / max(luma, 1e-4) }
    var angle: Double {
        var a = atan2(cr, cb) * 180 / .pi
        if a < 0 { a += 360 }
        return a
    }
    var ire: Int { Int((luma * 100).rounded()) }

    /// Degrees away from the skin-tone line (negative = toward red, positive = toward yellow).
    var skinLineOffset: Double { angle - WhiteBalanceMath.skinLineDegrees }

    var hueDescription: String {
        let d = skinLineOffset
        if chroma < 0.01 { return "Almost no colour — is this skin?" }
        if abs(d) < 3 { return "On the skin-tone line" }
        let amount = String(format: "%.0f°", abs(d))
        return d < 0 ? "\(amount) toward red / magenta" : "\(amount) toward yellow / green"
    }

    var brightnessDescription: String {
        switch luma {
        case ..<0.30: return "Dark"
        case ..<0.40: return "A little dark"
        case ..<0.75: return "Good"
        case ..<0.85: return "Bright"
        default: return "Too bright — detail may be lost"
        }
    }
}

// MARK: - Scopes

struct ScopeResult {
    var waveform: CGImage?
    var vectorscope: CGImage?
    var face: SkinMeasure?
}

/// Builds waveform and vectorscope images from an 8-bit RGBA frame (rows top
/// to bottom, display-encoded Rec.709).
enum ScopeAnalyzer {
    /// Cb/Cr shown from -range to +range on the vectorscope (±0.5 is full scale).
    static let vectorRange = 0.4
    static let waveformSize = (width: 256, height: 160)
    static let vectorSize = 192

    /// Position (0...1, top-left origin) of a Cb/Cr value on the vectorscope.
    static func vectorPoint(cb: Double, cr: Double) -> CGPoint {
        CGPoint(x: 0.5 + cb / vectorRange * 0.5, y: 0.5 - cr / vectorRange * 0.5)
    }

    /// 75% colour-bar targets (label, cb, cr), the usual vectorscope boxes.
    static let targets: [(String, Double, Double)] = {
        let bars: [(String, Double, Double, Double)] = [
            ("R", 1, 0, 0), ("Mg", 1, 0, 1), ("B", 0, 0, 1),
            ("Cy", 0, 1, 1), ("G", 0, 1, 0), ("Yl", 1, 1, 0),
        ]
        return bars.map { name, r, g, b in
            let m = SkinMeasure(r: r * 0.75, g: g * 0.75, b: b * 0.75)
            return (name, m.cb, m.cr)
        }
    }()

    /// Average colour of a rectangle (pixel coordinates, top-left origin).
    static func average(rgba: [UInt8], width: Int, height: Int, rect: CGRect) -> SkinMeasure? {
        let x0 = max(0, Int(rect.minX)), x1 = min(width, Int(rect.maxX.rounded(.up)))
        let y0 = max(0, Int(rect.minY)), y1 = min(height, Int(rect.maxY.rounded(.up)))
        guard x1 > x0, y1 > y0, rgba.count >= width * height * 4 else { return nil }
        var r = 0.0, g = 0.0, b = 0.0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let i = (y * width + x) * 4
                r += Double(rgba[i]); g += Double(rgba[i + 1]); b += Double(rgba[i + 2])
            }
        }
        let n = Double((x1 - x0) * (y1 - y0)) * 255
        return SkinMeasure(r: r / n, g: g / n, b: b / n)
    }

    /// Raw scope counts (exposed for tests).
    static func histograms(rgba: [UInt8], width: Int, height: Int, step: Int = 1)
        -> (waveform: [Int], vector: [Int], samples: Int) {
        let ww = waveformSize.width, wh = waveformSize.height, vs = vectorSize
        var wave = [Int](repeating: 0, count: ww * wh)
        var vec = [Int](repeating: 0, count: vs * vs)
        var samples = 0
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return (wave, vec, 0) }
        let s = max(1, step)
        var y = 0
        while y < height {
            var x = 0
            while x < width {
                let i = (y * width + x) * 4
                let m = SkinMeasure(r: Double(rgba[i]) / 255, g: Double(rgba[i + 1]) / 255, b: Double(rgba[i + 2]) / 255)
                let col = x * ww / width
                let level = min(wh - 1, max(0, Int(m.luma * Double(wh - 1) + 0.5)))
                wave[(wh - 1 - level) * ww + col] += 1
                let p = vectorPoint(cb: m.cb, cr: m.cr)
                let vx = Int(p.x * Double(vs)), vy = Int(p.y * Double(vs))
                if vx >= 0, vx < vs, vy >= 0, vy < vs { vec[vy * vs + vx] += 1 }
                samples += 1
                x += s
            }
            y += s
        }
        return (wave, vec, samples)
    }

    static func analyze(rgba: [UInt8], width: Int, height: Int, step: Int = 1, facePatch: CGRect? = nil) -> ScopeResult {
        let h = histograms(rgba: rgba, width: width, height: height, step: step)
        guard h.samples > 0 else { return ScopeResult() }
        let ww = waveformSize.width, wh = waveformSize.height, vs = vectorSize

        // Waveform: soft mint trace, brightness grows with how many pixels hit each spot.
        let perColumn = Double(h.samples) / Double(ww)
        let wScale = max(1, perColumn / 30)
        var wPixels = [UInt8](repeating: 0, count: ww * wh * 4)
        for i in 0..<(ww * wh) where h.waveform[i] > 0 {
            let v = 1 - exp(-Double(h.waveform[i]) / wScale)
            let a = 0.25 + 0.75 * v
            wPixels[i * 4 + 0] = UInt8(min(255, 200 * a))
            wPixels[i * 4 + 1] = UInt8(min(255, 245 * a))
            wPixels[i * 4 + 2] = UInt8(min(255, 215 * a))
            wPixels[i * 4 + 3] = UInt8(min(255, 255 * a))
        }

        // Vectorscope: each dot is drawn in the hue it represents.
        let vScale = max(1, Double(h.samples) / 3000)
        var vPixels = [UInt8](repeating: 0, count: vs * vs * 4)
        for i in 0..<(vs * vs) where h.vector[i] > 0 {
            let v = 1 - exp(-Double(h.vector[i]) / vScale)
            let a = 0.3 + 0.7 * v
            let cb = (Double(i % vs) / Double(vs) - 0.5) * 2 * vectorRange * 1.8
            let cr = (0.5 - Double(i / vs) / Double(vs)) * 2 * vectorRange * 1.8
            let y = 0.7
            let r = min(1, max(0, y + 1.5748 * cr))
            let b = min(1, max(0, y + 1.8556 * cb))
            let g = min(1, max(0, (y - 0.2126 * r - 0.0722 * b) / 0.7152))
            vPixels[i * 4 + 0] = UInt8(255 * r * a)
            vPixels[i * 4 + 1] = UInt8(255 * g * a)
            vPixels[i * 4 + 2] = UInt8(255 * b * a)
            vPixels[i * 4 + 3] = UInt8(255 * a)
        }

        let face = facePatch.flatMap { average(rgba: rgba, width: width, height: height, rect: $0) }
        return ScopeResult(waveform: makeImage(wPixels, ww, wh), vectorscope: makeImage(vPixels, vs, vs), face: face)
    }

    /// Premultiplied RGBA8 → CGImage.
    static func makeImage(_ pixels: [UInt8], _ width: Int, _ height: Int,
                          space: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
