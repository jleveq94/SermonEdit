import AVFoundation
import CoreImage
import Foundation

/// Frame sampling, scopes and Color Match profiles.
extension EditorModel {

    // MARK: Frames

    /// The original (ungraded) frame at `t`, at up to 1920 px.
    func sourceStill(at t: Double, tolerance: Double = 0) async throws -> CIImage {
        if let c = stillCache, abs(c.time - t) < 0.0005 { return c.image }
        guard let info else { throw CancellationError() }
        let gen = AVAssetImageGenerator(asset: info.asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1920, height: 1920)
        let tol = CMTime(seconds: tolerance, preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol
        let result = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600))
        var img = CIImage(cgImage: result.image)
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        stillCache = (t, img)
        return img
    }

    /// The small square that gets measured around a click (about 2% of the picture height).
    static func patchRect(in extent: CGRect, at point: CGPoint) -> CGRect {
        let side = max(4, extent.height * 0.022)
        let cx = extent.minX + point.x * extent.width
        let cy = extent.maxY - point.y * extent.height     // Core Image's origin is bottom-left
        return CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side).intersection(extent)
    }

    /// Average linear-light RGB of the original picture around `point` (0...1, top-left origin).
    func measureLinear(_ image: CIImage, at point: CGPoint) -> (Double, Double, Double)? {
        guard let px = average(image, at: point, colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!) else { return nil }
        return (px[0], px[1], px[2])
    }

    /// Display-referred colour of the *graded* picture around `point`.
    func measureGraded(_ image: CIImage, at point: CGPoint) -> SkinMeasure? {
        let graded = renderer.gradedStill(image, respectBypass: false).cropped(to: image.extent)
        guard let px = average(graded, at: point, colorSpace: FrameRenderer.rec709) else { return nil }
        return SkinMeasure(r: px[0], g: px[1], b: px[2])
    }

    private func average(_ image: CIImage, at point: CGPoint, colorSpace: CGColorSpace) -> [Double]? {
        let patch = Self.patchRect(in: image.extent, at: point)
        guard !patch.isEmpty else { return nil }
        let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: patch)])
        var px = [Float](repeating: 0, count: 4)
        FrameRenderer.context.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                     format: .RGBAf, colorSpace: colorSpace)
        return px.prefix(3).map(Double.init)
    }

    /// Renders an image to 8-bit Rec.709 RGBA at `width` pixels wide (rows top to bottom).
    func renderBitmap(_ image: CIImage, width: Int) -> (bytes: [UInt8], width: Int, height: Int) {
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return ([], 0, 0) }
        let scale = CGFloat(width) / e.width
        let h = max(1, Int((e.height * scale).rounded()))
        let scaled = image
            .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        var bytes = [UInt8](repeating: 0, count: width * h * 4)
        FrameRenderer.context.render(scaled, toBitmap: &bytes, rowBytes: width * 4,
                                     bounds: CGRect(x: 0, y: 0, width: width, height: h),
                                     format: .RGBA8, colorSpace: FrameRenderer.rec709)
        return (bytes, width, h)
    }

    // MARK: Scopes

    /// Scopes for the frame showing in the viewer, as it will export.
    func computeScopes(at t: Double) async -> ScopeResult? {
        guard hasVideo, let still = try? await sourceStill(at: t, tolerance: isPlaying ? 0.25 : 0) else { return nil }
        let bm = renderBitmap(renderer.gradedStill(still), width: 480)
        return await Task.detached(priority: .userInitiated) {
            ScopeAnalyzer.analyze(rgba: bm.bytes, width: bm.width, height: bm.height)
        }.value
    }

    // MARK: Color Match

    /// White-balances from the face at `face` and sets exposure, either to a
    /// saved profile (exact match) or, the first time, to natural skin.
    /// Returns a message if the face couldn't be measured.
    func colorMatch(still: CIImage, face: CGPoint, profile: ColorMatchProfile?) -> String? {
        guard let px = measureLinear(still, at: face) else { return "Couldn't measure that spot. Try clicking again." }
        let result: Result<WhiteBalance, WhiteBalanceMath.Failure>
        if let profile {
            result = WhiteBalanceMath.balance(for: px, skinAngle: profile.skinAngle, skinChroma: profile.skinChroma, pull: 1)
        } else {
            result = WhiteBalanceMath.balance(for: px, target: .skin)
        }
        switch result {
        case .failure(.tooDark):
            return "That spot is too dark to measure. Pick a frame where the face is lit, or click the forehead or cheek."
        case .failure(.clipped):
            return "That spot is overexposed (pure white). Click a part of the face with some detail."
        case .success(let wb):
            var g = profile?.look ?? project.grade
            g.whiteBalance = wb
            if profile != nil { g.exposure = 0 }
            project.grade = g
        }
        if let profile {
            matchFaceBrightness(still: still, face: face, target: profile.faceLuma)
        } else if let m = measureGraded(still, at: face), !(0.40...0.75).contains(m.luma) {
            matchFaceBrightness(still: still, face: face, target: min(max(m.luma, 0.45), 0.70))
        }
        return nil
    }

    /// Adjusts exposure until the face reaches `target` brightness (Y').
    func matchFaceBrightness(still: CIImage, face: CGPoint, target: Double) {
        for _ in 0..<6 {
            guard let m = measureGraded(still, at: face) else { return }
            if abs(m.luma - target) < 0.004 { return }
            let delta = log2(WhiteBalanceMath.decode(target) / WhiteBalanceMath.decode(max(m.luma, 0.02)))
            let next = min(max(project.grade.exposure + delta * 0.9, -2), 2)
            if abs(next - project.grade.exposure) < 0.001 { return }
            project.grade.exposure = next
        }
    }

    /// Captures the current result as a profile (or updates `existing`).
    func makeColorProfile(name: String, still: CIImage, face: CGPoint, updating existing: ColorMatchProfile? = nil) -> ColorMatchProfile? {
        guard let px = measureLinear(still, at: face), let m = measureGraded(still, at: face) else { return nil }
        let wb = project.grade.whiteBalance
        let stats = WhiteBalanceMath.skinStats((px.0 * wb.r, px.1 * wb.g, px.2 * wb.b))
        var look = project.grade
        look.whiteBalance = WhiteBalance()
        look.exposure = 0
        var p = existing ?? ColorMatchProfile(name: name, skinAngle: 0, skinChroma: 0, faceLuma: 0, look: look)
        p.name = name
        p.skinAngle = stats.angle
        p.skinChroma = stats.chroma
        p.faceLuma = m.luma
        p.faceCb = m.cb
        p.faceCr = m.cr
        p.look = look
        return p
    }

    // MARK: Profile storage

    static var colorProfileDirectory: URL { appDirectory(.applicationSupportDirectory, "ColorMatch") }

    var lastColorProfileID: UUID? {
        get { UserDefaults.standard.string(forKey: "lastColorProfile").flatMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "lastColorProfile") }
    }

    var lastColorProfile: ColorMatchProfile? {
        guard let id = lastColorProfileID else { return nil }
        return colorProfiles.first { $0.id == id }
    }

    func loadColorProfiles() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.colorProfileDirectory, includingPropertiesForKeys: nil)) ?? []
        colorProfiles = files.filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(ColorMatchProfile.self, from: $0) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func saveColorProfile(_ p: ColorMatchProfile) {
        do {
            let data = try JSONEncoder.pretty.encode(p)
            try data.write(to: Self.colorProfileDirectory.appendingPathComponent(p.id.uuidString + ".json"))
            lastColorProfileID = p.id
            loadColorProfiles()
        } catch {
            alertMessage = "Could not save the Color Match profile: \(error.localizedDescription)"
        }
    }

    func deleteColorProfile(_ p: ColorMatchProfile) {
        try? FileManager.default.removeItem(at: Self.colorProfileDirectory.appendingPathComponent(p.id.uuidString + ".json"))
        if lastColorProfileID == p.id { lastColorProfileID = nil }
        loadColorProfiles()
    }
}
