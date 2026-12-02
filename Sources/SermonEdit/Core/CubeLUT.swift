import Foundation

/// A 3D LUT loaded from an Adobe/Resolve `.cube` file.
struct CubeLUT: Equatable {
    var size: Int
    /// RGB triples, red index changing fastest (the `.cube` order).
    var values: [Float]
    var domainMin: (Float, Float, Float) = (0, 0, 0)
    var domainMax: (Float, Float, Float) = (1, 1, 1)

    static func == (a: CubeLUT, b: CubeLUT) -> Bool {
        a.size == b.size && a.values == b.values
    }

    enum ParseError: LocalizedError {
        case notA3DLUT
        case badSize
        case wrongValueCount(expected: Int, got: Int)

        var errorDescription: String? {
            switch self {
            case .notA3DLUT: return "This .cube file is a 1D LUT. Only 3D LUTs are supported."
            case .badSize: return "The LUT_3D_SIZE in this file is missing or invalid."
            case let .wrongValueCount(e, g): return "The LUT should have \(e) entries but has \(g)."
            }
        }
    }

    init(size: Int, values: [Float]) {
        self.size = size
        self.values = values
    }

    init(contentsOf url: URL) throws {
        try self.init(text: String(contentsOf: url, encoding: .utf8))
    }

    init(text: String) throws {
        var size = 0
        var values: [Float] = []
        var dMin: (Float, Float, Float) = (0, 0, 0)
        var dMax: (Float, Float, Float) = (1, 1, 1)
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let key = parts.first else { continue }
            switch key.uppercased() {
            case "TITLE":
                continue
            case "LUT_1D_SIZE":
                throw ParseError.notA3DLUT
            case "LUT_3D_SIZE":
                guard parts.count > 1, let n = Int(parts[1]), n >= 2, n <= 256 else { throw ParseError.badSize }
                size = n
                values.reserveCapacity(n * n * n * 3)
            case "DOMAIN_MIN":
                if parts.count >= 4, let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) { dMin = (r, g, b) }
            case "DOMAIN_MAX":
                if parts.count >= 4, let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) { dMax = (r, g, b) }
            default:
                if parts.count >= 3, let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) {
                    values.append(contentsOf: [r, g, b])
                }
            }
        }
        guard size > 0 else { throw ParseError.badSize }
        let expected = size * size * size * 3
        guard values.count == expected else {
            throw ParseError.wrongValueCount(expected: expected / 3, got: values.count / 3)
        }
        self.size = size
        self.values = values
        self.domainMin = dMin
        self.domainMax = dMax
    }

    /// Trilinear lookup. Input in 0...1 (relative to the LUT domain).
    func sample(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        func norm(_ v: Double, _ lo: Float, _ hi: Float) -> Double {
            let span = Double(hi - lo)
            return span > 0 ? (v - Double(lo)) / span : v
        }
        let n = size - 1
        let fr = min(max(norm(r, domainMin.0, domainMax.0), 0), 1) * Double(n)
        let fg = min(max(norm(g, domainMin.1, domainMax.1), 0), 1) * Double(n)
        let fb = min(max(norm(b, domainMin.2, domainMax.2), 0), 1) * Double(n)
        // size >= 2, so n >= 1 and every index below is in range.
        let r0 = min(Int(fr), n - 1), g0 = min(Int(fg), n - 1), b0 = min(Int(fb), n - 1)
        let r1 = min(r0 + 1, n), g1 = min(g0 + 1, n), b1 = min(b0 + 1, n)
        let dr = fr - Double(r0), dg = fg - Double(g0), db = fb - Double(b0)

        func at(_ ri: Int, _ gi: Int, _ bi: Int) -> (Double, Double, Double) {
            let i = (ri + gi * size + bi * size * size) * 3
            return (Double(values[i]), Double(values[i + 1]), Double(values[i + 2]))
        }
        func lerp(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> (Double, Double, Double) {
            (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
        }
        let c00 = lerp(at(r0, g0, b0), at(r1, g0, b0), dr)
        let c10 = lerp(at(r0, g1, b0), at(r1, g1, b0), dr)
        let c01 = lerp(at(r0, g0, b1), at(r1, g0, b1), dr)
        let c11 = lerp(at(r0, g1, b1), at(r1, g1, b1), dr)
        let c0 = lerp(c00, c10, dg)
        let c1 = lerp(c01, c11, dg)
        return lerp(c0, c1, db)
    }
}
