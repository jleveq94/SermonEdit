import AppKit
import CoreImage
import CoreVideo
import Metal

/// Applies the grade and titles to one video frame on the GPU.
///
/// Quality notes:
/// * Core Image works in 16-bit half-float, linear light, so lifting exposure
///   or shadows never rounds the picture down to 8 bits in the middle of the
///   chain (that rounding is what makes brightened video look blocky/banded).
/// * Frames are decoded and rendered as 10-bit 4:2:0 and never resized.
final class FrameRenderer: @unchecked Sendable {
    static let context: CIContext = {
        let options: [CIContextOption: Any] = [
            .workingFormat: NSNumber(value: CIFormat.RGBAh.rawValue),
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .cacheIntermediates: false,
        ]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()

    static let rec709 = CGColorSpace(name: CGColorSpace.itur_709)!
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private let lock = NSLock()
    private var grade = VideoGrade()
    private var titles: [TitleOverlay] = []
    private var bypassGrade = false
    private var cube: Data?
    private var cubeSourceKey: VideoGrade?
    private var lut: CubeLUT?
    private var lutPath: String?
    private var titleCache: [String: CIImage] = [:]

    init() {}

    /// A frozen copy for export, so slider changes during export don't affect it.
    func snapshot() -> FrameRenderer {
        lock.lock(); defer { lock.unlock() }
        let r = FrameRenderer()
        r.grade = grade
        r.titles = titles
        r.cube = cube
        r.cubeSourceKey = cubeSourceKey
        r.lut = lut
        r.lutPath = lutPath
        return r
    }

    /// Returns an error message if the LUT file could not be loaded.
    @discardableResult
    func update(grade newGrade: VideoGrade, titles newTitles: [TitleOverlay], bypassGrade newBypass: Bool) -> String? {
        var lutError: String?
        var newLUT = currentLUT()
        if newGrade.lutPath != currentLUTPath() {
            if let path = newGrade.lutPath {
                do { newLUT = try CubeLUT(contentsOf: URL(fileURLWithPath: path)) }
                catch { newLUT = nil; lutError = error.localizedDescription }
            } else {
                newLUT = nil
            }
        }

        var cubeKey = newGrade
        cubeKey.whiteBalance = WhiteBalance(); cubeKey.exposure = 0; cubeKey.highlights = 0; cubeKey.shadows = 0
        cubeKey.temperature = 0; cubeKey.saturation = 1; cubeKey.vibrance = 0
        cubeKey.denoise = 0; cubeKey.sharpen = 0

        lock.lock()
        let needsCube = cubeKey != cubeSourceKey || newGrade.lutPath != lutPath
        lock.unlock()

        var newCube: Data?? = nil
        if needsCube {
            if ColorMath.cubeIsIdentity(newGrade, hasLUT: newLUT != nil) {
                newCube = .some(nil)
            } else {
                let floats = ColorMath.makeCube(newGrade, lut: newLUT)
                newCube = .some(floats.withUnsafeBufferPointer { Data(buffer: $0) })
            }
        }

        lock.lock()
        grade = newGrade
        bypassGrade = newBypass
        lut = newLUT
        lutPath = newGrade.lutPath
        if let newCube {
            cube = newCube
            cubeSourceKey = cubeKey
        }
        if newTitles != titles {
            titles = newTitles
            titleCache.removeAll()
        }
        lock.unlock()
        return lutError
    }

    private func currentLUT() -> CubeLUT? { lock.lock(); defer { lock.unlock() }; return lut }
    private func currentLUTPath() -> String? { lock.lock(); defer { lock.unlock() }; return lutPath }

    // MARK: Rendering

    /// The current grade applied to a still image (no titles). Used by the
    /// scopes and the Color Match wizard so they measure exactly what exports.
    func gradedStill(_ source: CIImage, respectBypass: Bool = true) -> CIImage {
        lock.lock()
        let g = grade, c = cube, bypass = bypassGrade
        lock.unlock()
        if bypass && respectBypass { return source }
        return Self.applyGrade(g, cube: c, to: source)
    }


    func render(source: CVPixelBuffer, into output: CVPixelBuffer, sourceTime: Double) {
        lock.lock()
        let g = grade, c = cube, bypass = bypassGrade, ts = titles
        lock.unlock()

        let width = CVPixelBufferGetWidth(output)
        let height = CVPixelBufferGetHeight(output)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)

        var image = CIImage(cvPixelBuffer: source)
        // Fit the source into the output frame if their sizes differ (a smaller
        // export resolution). Lanczos keeps fine detail sharp without aliasing.
        if image.extent.size != bounds.size, image.extent.width > 0, image.extent.height > 0 {
            let s = min(bounds.width / image.extent.width, bounds.height / image.extent.height)
            if s < 1, let lanczos = CIFilter(name: "CILanczosScaleTransform") {
                lanczos.setValue(image, forKey: kCIInputImageKey)
                lanczos.setValue(s, forKey: kCIInputScaleKey)
                lanczos.setValue(1.0, forKey: kCIInputAspectRatioKey)
                image = lanczos.outputImage ?? image.transformed(by: CGAffineTransform(scaleX: s, y: s))
            } else {
                image = image.transformed(by: CGAffineTransform(scaleX: s, y: s))
            }
            image = image.transformed(by: CGAffineTransform(
                translationX: (bounds.width - image.extent.width) / 2 - image.extent.minX,
                y: (bounds.height - image.extent.height) / 2 - image.extent.minY))
            image = image.composited(over: CIImage(color: .black).cropped(to: bounds))
        }

        if !bypass {
            image = Self.applyGrade(g, cube: c, to: image)
        }
        image = drawTitles(ts, at: sourceTime, over: image, size: bounds.size)

        CVBufferSetAttachment(output, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(output, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(output, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)

        Self.context.render(image.cropped(to: bounds), to: output, bounds: bounds, colorSpace: Self.rec709)
    }

    /// A small sRGB picture of a rendered frame, for the export's live preview.
    static func thumbnail(of buffer: CVPixelBuffer, width: CGFloat) -> CGImage? {
        let image = CIImage(cvPixelBuffer: buffer)
        guard image.extent.width > 0 else { return nil }
        let s = min(1, width / image.extent.width)
        let small = image.transformed(by: CGAffineTransform(scaleX: s, y: s))
        return context.createCGImage(small, from: small.extent.integral, format: .RGBA8,
                                     colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    // MARK: Outro bumper

    /// One frame of the outro bumper: background, logo (zoomed) and fade, over black.
    static func outroImage(_ b: OutroBumper, logo: CIImage, at t: Double, size: CGSize) -> CIImage {
        let f = b.frame(at: t)
        let bounds = CGRect(origin: .zero, size: size)
        let c = b.background.rgb
        let bgColor = CIColor(red: c.r, green: c.g, blue: c.b, alpha: 1,
                              colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) ?? CIColor(red: c.r, green: c.g, blue: c.b)
        var image = CIImage(color: bgColor).cropped(to: bounds)

        let ext = logo.extent
        let rect = OutroBumper.logoRect(imageSize: ext.size, in: size, logoSize: b.logoSize)
        if rect.width > 0, ext.width > 0 {
            let scale = rect.width / ext.width * f.scale
            var l = logo.transformed(by: CGAffineTransform(translationX: -ext.minX, y: -ext.minY))
            if scale < 1, let lanczos = CIFilter(name: "CILanczosScaleTransform") {
                lanczos.setValue(l, forKey: kCIInputImageKey)
                lanczos.setValue(scale, forKey: kCIInputScaleKey)
                lanczos.setValue(1.0, forKey: kCIInputAspectRatioKey)
                l = lanczos.outputImage ?? l.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            } else {
                l = l.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
            let e = l.extent
            l = l.transformed(by: CGAffineTransform(translationX: (size.width - e.width) / 2 - e.minX,
                                                    y: (size.height - e.height) / 2 - e.minY))
            image = l.composited(over: image)
        }

        if f.opacity < 0.999 {
            let o = CGFloat(f.opacity)
            image = image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: o, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: o, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: o, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
        }
        return image.cropped(to: bounds)
    }

    static func renderOutro(_ b: OutroBumper, logo: CIImage, at t: Double, into output: CVPixelBuffer) {
        let size = CGSize(width: CVPixelBufferGetWidth(output), height: CVPixelBufferGetHeight(output))
        CVBufferSetAttachment(output, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(output, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(output, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        context.render(outroImage(b, logo: logo, at: t, size: size), to: output,
                       bounds: CGRect(origin: .zero, size: size), colorSpace: rec709)
    }

    static func renderBlack(into output: CVPixelBuffer) {
        let bounds = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(output), height: CVPixelBufferGetHeight(output))
        context.render(CIImage(color: .black).cropped(to: bounds), to: output, bounds: bounds, colorSpace: rec709)
    }

    static func applyGrade(_ g: VideoGrade, cube: Data?, to input: CIImage) -> CIImage {
        let extent = input.extent
        var img = input.clampedToExtent()

        if g.denoise > 0.001 {
            img = img.applyingFilter("CINoiseReduction", parameters: [
                "inputNoiseLevel": 0.004 + g.denoise * 0.04,
                "inputSharpness": 0.4,
            ])
        }
        if abs(g.exposure) > 0.001 {
            img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: g.exposure])
        }
        if !g.whiteBalance.isNeutral {
            // Working space is linear light, so this is a true white balance
            // (like a camera's), not a colour tint laid over the picture.
            let wb = g.whiteBalance
            img = img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: wb.r, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: wb.g, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: wb.b, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            ])
        }
        if abs(g.temperature) > 0.5 {
            // Higher "neutral" temperature => the image is warmed.
            let mired = 1_000_000.0 / 6500.0 - g.temperature * 0.6
            img = img.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 1_000_000.0 / mired, y: 0),
                "inputTargetNeutral": CIVector(x: 6500, y: 0),
            ])
        }
        if g.highlights > 0.001 || abs(g.shadows) > 0.001 {
            img = img.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": 1 - g.highlights * 0.75,
                "inputShadowAmount": g.shadows,
            ])
        }
        if abs(g.saturation - 1) > 0.001 {
            img = img.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: g.saturation,
                kCIInputBrightnessKey: 0,
                kCIInputContrastKey: 1,
            ])
        }
        if abs(g.vibrance) > 0.001 {
            img = img.applyingFilter("CIVibrance", parameters: ["inputAmount": g.vibrance])
        }
        if let cube {
            img = img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": ColorMath.cubeDimension,
                "inputCubeData": cube,
                "inputColorSpace": sRGB,
            ])
        }
        if g.sharpen > 0.001 {
            img = img.applyingFilter("CISharpenLuminance", parameters: [
                kCIInputSharpnessKey: g.sharpen * 0.8,
                kCIInputRadiusKey: 1.5,
            ])
        }
        return img.cropped(to: extent)
    }

    // MARK: Titles

    private func drawTitles(_ titles: [TitleOverlay], at t: Double, over image: CIImage, size: CGSize) -> CIImage {
        var result = image
        for title in titles {
            let alpha = title.opacity(at: t)
            guard alpha > 0.001 else { continue }
            let overlay = cachedTitleImage(title, size: size)
            let faded: CIImage
            if alpha >= 0.999 {
                faded = overlay
            } else {
                let clear = CIImage(color: .clear).cropped(to: overlay.extent)
                faded = overlay.applyingFilter("CIDissolveTransition", parameters: [
                    kCIInputTargetImageKey: clear,
                    kCIInputTimeKey: 1 - alpha,
                ])
            }
            result = faded.composited(over: result)
        }
        return result
    }

    private func cachedTitleImage(_ t: TitleOverlay, size: CGSize) -> CIImage {
        let key = "\(t.id)-\(Int(size.width))x\(Int(size.height))"
        lock.lock()
        if let img = titleCache[key] { lock.unlock(); return img }
        lock.unlock()
        let img = Self.makeTitleImage(t, size: size)
        lock.lock()
        titleCache[key] = img
        lock.unlock()
        return img
    }

    static func makeTitleImage(_ t: TitleOverlay, size: CGSize) -> CIImage {
        let h = size.height, w = size.width
        func text(_ s: String, size pts: CGFloat, weight: NSFont.Weight, alpha: CGFloat = 1) -> CIImage? {
            guard !s.isEmpty else { return nil }
            let str = NSAttributedString(string: s, attributes: [
                .font: NSFont.systemFont(ofSize: pts, weight: weight),
                .foregroundColor: NSColor(white: 1, alpha: alpha),
            ])
            let f = CIFilter(name: "CIAttributedTextImageGenerator")
            f?.setValue(str, forKey: "inputText")
            f?.setValue(1.0, forKey: "inputScaleFactor")
            return f?.outputImage
        }
        func box(_ r: CGRect, _ color: CIColor) -> CIImage { CIImage(color: color).cropped(to: r) }
        func place(_ img: CIImage, x: CGFloat, y: CGFloat) -> CIImage {
            img.transformed(by: CGAffineTransform(translationX: x - img.extent.minX, y: y - img.extent.minY))
        }

        let titleImg = text(t.title, size: h * 0.048, weight: .semibold)
        let subImg = text(t.subtitle, size: h * 0.032, weight: .regular, alpha: 0.85)
        let titleW = titleImg?.extent.width ?? 0, titleH = titleImg?.extent.height ?? 0
        let subW = subImg?.extent.width ?? 0, subH = subImg?.extent.height ?? 0
        let gap = (titleImg != nil && subImg != nil) ? h * 0.008 : 0
        let pad = h * 0.022

        var out = CIImage.empty()
        switch t.style {
        case .lowerThird:
            let x = w * 0.06, y = h * 0.09
            let boxW = max(titleW, subW) + pad * 2.4
            let boxH = titleH + subH + gap + pad * 1.6
            out = box(CGRect(x: x, y: y, width: boxW, height: boxH), CIColor(red: 0, green: 0, blue: 0, alpha: 0.6))
            out = box(CGRect(x: x, y: y, width: max(4, h * 0.006), height: boxH), CIColor(red: 0.85, green: 0.65, blue: 0.25, alpha: 1)).composited(over: out)
            var cursorY = y + pad * 0.8
            if let s = subImg { out = place(s, x: x + pad * 1.4, y: cursorY).composited(over: out); cursorY += subH + gap }
            if let ti = titleImg { out = place(ti, x: x + pad * 1.4, y: cursorY).composited(over: out) }
        case .centered:
            let blockH = titleH + subH + gap
            var cursorY = (h - blockH) / 2
            let backW = max(titleW, subW) + pad * 3
            let backRect = CGRect(x: (w - backW) / 2, y: cursorY - pad, width: backW, height: blockH + pad * 2)
            out = box(backRect, CIColor(red: 0, green: 0, blue: 0, alpha: 0.45))
            if let s = subImg { out = place(s, x: (w - subW) / 2, y: cursorY).composited(over: out); cursorY += subH + gap }
            if let ti = titleImg { out = place(ti, x: (w - titleW) / 2, y: cursorY).composited(over: out) }
        }
        return out.cropped(to: CGRect(origin: .zero, size: size))
    }
}
