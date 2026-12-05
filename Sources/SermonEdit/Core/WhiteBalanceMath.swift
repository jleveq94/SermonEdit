import Foundation

/// Works out a white balance from a colour sampled in the picture.
///
/// * **Skin:** human skin tones, light or dark, sit on (or very near) the same
///   hue line on a broadcast vectorscope — about 123° in Rec.709 Cb/Cr, between
///   red and yellow (the X-Rite ColorChecker "light skin" and "dark skin"
///   patches measure 123° and 122°). A green/magenta cast pushes skin off that
///   line; a warm/cool cast mostly makes skin too orange or too pale. So the
///   sample is moved onto the line, and its saturation is pulled most of the
///   way toward that of real skin under neutral light. The gains that do this
///   are applied to the whole picture, which neutralises the light itself.
/// * **White / grey:** gains that make the sample exactly neutral.
///
/// Gains are computed in linear light and normalised so overall brightness
/// does not change.
enum WhiteBalanceMath {
    enum Target { case skin, neutral }

    enum Failure: Error, Equatable {
        case tooDark, clipped
    }

    /// Vectorscope skin-tone ("I") line, degrees from +Cb toward +Cr.
    static let skinLineDegrees = 123.0
    /// Typical skin saturation under neutral light, as chroma / luma (Y').
    static let skinChromaReference = 0.20
    /// How strongly the sample's saturation is pulled toward the reference
    /// (1 = fully). Leaves some room for naturally paler or richer skin.
    static let skinChromaPull = 0.75
    static let skinChromaRange = 0.12...0.45
    static let gainRange = 0.4...2.5

    /// `sample` is linear-light RGB (Rec.709 primaries), as read from the source frame.
    static func balance(for sample: (Double, Double, Double), target: Target) -> Result<WhiteBalance, Failure> {
        switch target {
        case .skin:
            return balance(for: sample, skinAngle: skinLineDegrees, skinChroma: skinChromaReference, pull: skinChromaPull)
        case .neutral:
            return solve(sample) { p in
                let y = 0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]
                return [y, y, y]
            }
        }
    }

    /// Moves the skin sample to a given hue angle and saturation (chroma / luma).
    /// `pull` = how far the saturation moves toward `skinChroma` (1 = exactly).
    /// Used with a saved Color Match profile so a speaker's skin comes out the
    /// same every week.
    static func balance(for sample: (Double, Double, Double), skinAngle: Double, skinChroma: Double,
                        pull: Double) -> Result<WhiteBalance, Failure> {
        solve(sample) { p in
            let e = p.map(encode)
            let y = 0.2126 * e[0] + 0.7152 * e[1] + 0.0722 * e[2]
            let cb = (e[2] - y) / 1.8556
            let cr = (e[0] - y) / 1.5748
            let measured = max((cb * cb + cr * cr).squareRoot() / y, 0.01)
            let pulled = exp((1 - pull) * log(measured) + pull * log(max(skinChroma, 0.01)))
            let ratio = min(max(pulled, skinChromaRange.lowerBound), skinChromaRange.upperBound)
            let chroma = ratio * y
            let a = skinAngle * .pi / 180
            let r = y + 1.5748 * chroma * sin(a)
            let b = y + 1.8556 * chroma * cos(a)
            let g = (y - 0.2126 * r - 0.0722 * b) / 0.7152
            return [r, g, b].map { decode(min(max($0, 0), 1)) }
        }
    }

    /// Hue angle and saturation (chroma / luma) of a linear colour, in the same
    /// terms `balance(for:skinAngle:skinChroma:pull:)` targets.
    static func skinStats(_ c: (Double, Double, Double)) -> (angle: Double, chroma: Double) {
        let e = [c.0, c.1, c.2].map { encode(max($0, 0)) }
        let y = max(0.2126 * e[0] + 0.7152 * e[1] + 0.0722 * e[2], 1e-4)
        let cb = (e[2] - y) / 1.8556, cr = (e[0] - y) / 1.5748
        return (vectorscopeAngle(c), (cb * cb + cr * cr).squareRoot() / y)
    }

    /// Shared checks + gain solve: `target` maps the (validated) linear sample to the colour it should become.
    private static func solve(_ sample: (Double, Double, Double),
                              target: ([Double]) -> [Double]) -> Result<WhiteBalance, Failure> {
        let p = [sample.0, sample.1, sample.2].map { max($0, 0) }
        let yLinear = 0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]
        if yLinear < 0.006 || p.min()! < 0.0005 { return .failure(.tooDark) }
        if p.map(encode).max()! > 0.985 { return .failure(.clipped) }
        let t = target(p)
        var gains = (0..<3).map { t[$0] / p[$0] }
        // Keep overall brightness the same.
        let k = 0.2126 * gains[0] + 0.7152 * gains[1] + 0.0722 * gains[2]
        gains = gains.map { min(max($0 / k, gainRange.lowerBound), gainRange.upperBound) }
        return .success(WhiteBalance(r: gains[0], g: gains[1], b: gains[2]))
    }

    /// Hue angle (degrees, same convention as `skinLineDegrees`) of a linear RGB colour.
    static func vectorscopeAngle(_ c: (Double, Double, Double)) -> Double {
        let e = [c.0, c.1, c.2].map { encode(max($0, 0)) }
        let y = 0.2126 * e[0] + 0.7152 * e[1] + 0.0722 * e[2]
        let cb = (e[2] - y) / 1.8556, cr = (e[0] - y) / 1.5748
        var deg = atan2(cr, cb) * 180 / .pi
        if deg < 0 { deg += 360 }
        return deg
    }

    // sRGB / Rec.709 display transfer (the 2.2-ish curve of the viewer).
    static func encode(_ x: Double) -> Double {
        x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
    }

    static func decode(_ x: Double) -> Double {
        x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
    }
}
