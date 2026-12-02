import Foundation

/// The parts of the grade that are applied through one high-precision 3D LUT
/// (built in Float32, applied by Core Image on the GPU). Doing all the
/// tone-curve work in a single LUT avoids stacking several 8-bit steps, which
/// is what causes banding and blocky shadows when footage is brightened.
enum ColorMath {
    static let cubeDimension = 48

    /// True when the cube would do nothing, so it can be skipped entirely.
    static func cubeIsIdentity(_ g: VideoGrade, hasLUT: Bool) -> Bool {
        !hasLUT
            && abs(g.blacks) < 0.0005
            && abs(g.brightness) < 0.0005
            && abs(g.contrast) < 0.0005
            && abs(g.tint) < 0.05
            && g.lift.isNeutral && g.gamma.isNeutral && g.gain.isNeutral
    }

    /// Colour of a point on the wheel (same maths the wheel view draws with).
    static func hueColor(_ hue: Double) -> (Double, Double, Double) {
        let h = (hue.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) * 6
        let x = 1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)
        switch Int(h) {
        case 0: return (1, x, 0)
        case 1: return (x, 1, 0)
        case 2: return (0, 1, x)
        case 3: return (0, x, 1)
        case 4: return (x, 0, 1)
        default: return (1, 0, x)
        }
    }

    /// Per-channel offset (sums to zero) for a wheel puck position.
    static func wheelOffset(_ w: WheelValue) -> (Double, Double, Double) {
        let r = min(1, (w.x * w.x + w.y * w.y).squareRoot())
        guard r > 0.0001 else { return (0, 0, 0) }
        var angle = atan2(w.y, w.x)           // screen coords: clockwise
        if angle < 0 { angle += 2 * .pi }
        let c = hueColor(angle / (2 * .pi))
        let mean = (c.0 + c.1 + c.2) / 3
        return ((c.0 - mean) * r, (c.1 - mean) * r, (c.2 - mean) * r)
    }

    /// Grade one gamma-encoded (sRGB) colour.
    static func apply(_ g: VideoGrade, lut: CubeLUT?, r: Double, g gIn: Double, b: Double) -> (Double, Double, Double) {
        var c = [r, gIn, b]

        // Black level: negative lifts the blacks, positive deepens them.
        let blk = g.blacks * 0.08
        if blk > 0 {
            for i in 0..<3 { c[i] = (c[i] - blk) / (1 - blk) }
        } else if blk < 0 {
            let lift = -blk
            for i in 0..<3 { c[i] = lift + c[i] * (1 - lift) }
        }
        for i in 0..<3 { c[i] = min(max(c[i], 0), 1) }

        // Midtone brightness: a power curve keeps pure black and pure white
        // where they are, so brightening never clips or greys the image.
        if abs(g.brightness) > 0.0005 {
            let e = pow(2.0, -g.brightness * 0.85)
            for i in 0..<3 { c[i] = pow(c[i], e) }
        }

        // Contrast: smooth S-curve up, gentle flatten down. No clipping.
        if g.contrast > 0.0005 {
            for i in 0..<3 {
                let x = c[i]
                let s = x * x * (3 - 2 * x)
                c[i] = x + g.contrast * (s - x)
            }
        } else if g.contrast < -0.0005 {
            for i in 0..<3 { c[i] = 0.5 + (c[i] - 0.5) * (1 + g.contrast * 0.6) }
        }

        // Tint: positive = magenta, negative = green.
        let t = g.tint / 100
        if abs(t) > 0.0005 {
            c[0] *= 1 + 0.04 * t
            c[1] *= 1 - 0.12 * t
            c[2] *= 1 + 0.04 * t
        }

        // Lift / Gamma / Gain.
        let lo = wheelOffset(g.lift), go = wheelOffset(g.gamma), ko = wheelOffset(g.gain)
        let lOff = [lo.0, lo.1, lo.2], gOff = [go.0, go.1, go.2], kOff = [ko.0, ko.1, ko.2]
        for i in 0..<3 {
            let lift = g.lift.master * 0.15 + lOff[i] * 0.15
            let gamma = max(0.2, 1 + g.gamma.master * 0.5 + gOff[i] * 0.4)
            let gain = max(0, 1 + g.gain.master * 0.5 + kOff[i] * 0.35)
            var v = gain * (c[i] + lift * (1 - c[i]))
            v = pow(max(v, 0), 1 / gamma)
            c[i] = min(max(v, 0), 1)
        }

        // Creative LUT, blended by intensity.
        if let lut {
            let o = lut.sample(c[0], c[1], c[2])
            let k = min(max(g.lutIntensity, 0), 1)
            c[0] += (o.0 - c[0]) * k
            c[1] += (o.1 - c[1]) * k
            c[2] += (o.2 - c[2]) * k
        }
        return (min(max(c[0], 0), 1), min(max(c[1], 0), 1), min(max(c[2], 0), 1))
    }

    /// Float32 RGBA cube data in Core Image order (red fastest).
    static func makeCube(_ g: VideoGrade, lut: CubeLUT?, dimension n: Int = cubeDimension) -> [Float] {
        var data = [Float](repeating: 1, count: n * n * n * 4)
        let scale = 1 / Double(n - 1)
        var i = 0
        for bi in 0..<n {
            for gi in 0..<n {
                for ri in 0..<n {
                    let o = apply(g, lut: lut, r: Double(ri) * scale, g: Double(gi) * scale, b: Double(bi) * scale)
                    data[i] = Float(o.0)
                    data[i + 1] = Float(o.1)
                    data[i + 2] = Float(o.2)
                    data[i + 3] = 1
                    i += 4
                }
            }
        }
        return data
    }
}
