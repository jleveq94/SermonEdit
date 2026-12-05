import SwiftUI

/// Vectorscope: colour around a circle, saturation outward. Skin of every
/// complexion should sit on the dashed skin-tone line.
struct VectorscopeView: View {
    let image: CGImage?
    var face: SkinMeasure?
    /// Where a saved profile wants the face (Cb, Cr).
    var target: (cb: Double, cr: Double)?

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    let r = size.width / 2 - 1
                    func pt(_ cb: Double, _ cr: Double) -> CGPoint {
                        let p = ScopeAnalyzer.vectorPoint(cb: cb, cr: cr)
                        return CGPoint(x: p.x * size.width, y: p.y * size.height)
                    }
                    // Rings + crosshair
                    for f in [1.0, 0.5] {
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r * f, y: c.y - r * f, width: 2 * r * f, height: 2 * r * f)),
                                   with: .color(Theme.hairlineStrong), lineWidth: 1)
                    }
                    var cross = Path()
                    cross.move(to: CGPoint(x: c.x - r, y: c.y)); cross.addLine(to: CGPoint(x: c.x + r, y: c.y))
                    cross.move(to: CGPoint(x: c.x, y: c.y - r)); cross.addLine(to: CGPoint(x: c.x, y: c.y + r))
                    ctx.stroke(cross, with: .color(Theme.hairline), lineWidth: 1)

                    // Skin-tone line
                    let a = WhiteBalanceMath.skinLineDegrees * .pi / 180
                    var skin = Path()
                    skin.move(to: c)
                    skin.addLine(to: pt(cos(a) * ScopeAnalyzer.vectorRange, sin(a) * ScopeAnalyzer.vectorRange))
                    ctx.stroke(skin, with: .color(Theme.accent.opacity(0.85)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))

                    // 75% colour targets
                    for (name, cb, cr) in ScopeAnalyzer.targets {
                        let p = pt(cb, cr)
                        ctx.stroke(Path(CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)),
                                   with: .color(Theme.textFaint), lineWidth: 1)
                        let out = CGPoint(x: c.x + (p.x - c.x) * 1.16, y: c.y + (p.y - c.y) * 1.16)
                        ctx.draw(Text(name).font(.system(size: 8, weight: .semibold)).foregroundColor(Theme.textFaint), at: out)
                    }
                }
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.medium)
                        .blendMode(.screen)
                }
                Canvas { ctx, size in
                    func pt(_ cb: Double, _ cr: Double) -> CGPoint {
                        let p = ScopeAnalyzer.vectorPoint(cb: cb, cr: cr)
                        return CGPoint(x: p.x * size.width, y: p.y * size.height)
                    }
                    if let target {
                        // Saved profile target, shown as a ring on the skin line.
                        let p = pt(target.cb, target.cr)
                        ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)),
                                   with: .color(Theme.accent), style: StrokeStyle(lineWidth: 1.2, dash: [2, 2]))
                    }
                    if let face {
                        let p = pt(face.cb, face.cr)
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(.white))
                        ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)),
                                   with: .color(.black.opacity(0.8)), lineWidth: 1)
                    }
                }
            }
            .frame(width: s, height: s)
            .background(Circle().fill(Color.black.opacity(0.55)))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Luma waveform: left-to-right is the picture, bottom-to-top is brightness (0–100 IRE).
struct WaveformView: View {
    let image: CGImage?
    var faceLuma: Double?
    var targetLuma: Double?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.55))
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .padding(.leading, 22)
                    .padding(.vertical, 6)
            }
            Canvas { ctx, size in
                let left: CGFloat = 22, top: CGFloat = 6, h = size.height - 12
                func y(_ v: Double) -> CGFloat { top + h * CGFloat(1 - v) }
                for ire in [0, 25, 50, 75, 100] {
                    var p = Path()
                    p.move(to: CGPoint(x: left, y: y(Double(ire) / 100)))
                    p.addLine(to: CGPoint(x: size.width - 4, y: y(Double(ire) / 100)))
                    ctx.stroke(p, with: .color(ire == 0 || ire == 100 ? Theme.hairlineStrong : Theme.hairline),
                               style: StrokeStyle(lineWidth: 1, dash: ire == 0 || ire == 100 ? [] : [2, 3]))
                    ctx.draw(Text("\(ire)").font(.system(size: 8, design: .monospaced)).foregroundColor(Theme.textFaint),
                             at: CGPoint(x: 10, y: y(Double(ire) / 100)))
                }
                if let targetLuma {
                    var p = Path()
                    p.move(to: CGPoint(x: left, y: y(targetLuma))); p.addLine(to: CGPoint(x: size.width - 4, y: y(targetLuma)))
                    ctx.stroke(p, with: .color(Theme.accent.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                if let faceLuma {
                    var p = Path()
                    p.move(to: CGPoint(x: left, y: y(faceLuma))); p.addLine(to: CGPoint(x: size.width - 4, y: y(faceLuma)))
                    ctx.stroke(p, with: .color(.white.opacity(0.9)), lineWidth: 1)
                    ctx.draw(Text("FACE").font(.system(size: 7.5, weight: .bold)).foregroundColor(.white),
                             at: CGPoint(x: size.width - 20, y: y(faceLuma) - 6))
                }
            }
        }
    }
}

/// Scopes beside the viewer, following the playhead.
struct ScopesPanel: View {
    @EnvironmentObject var model: EditorModel
    @State var result: ScopeResult?

    private struct Key: Equatable {
        var time: Double
        var grade: VideoGrade
        var bypass: Bool
    }

    var body: some View {
        let key = Key(time: model.isPlaying ? (model.currentTime * 2).rounded() / 2 : model.currentTime,
                      grade: model.project.grade, bypass: model.compareOriginal)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("SCOPES").font(Theme.sectionTitle).tracking(0.9).foregroundStyle(Theme.textDim)
                Spacer()
                IconButton(icon: "xmark", size: 9, help: "Hide scopes") { model.showScopes = false }
            }
            label("Vectorscope", detail: "Skin belongs on the dashed line")
            VectorscopeView(image: result?.vectorscope)
            label("Waveform", detail: "Brightness, 0–100")
            WaveformView(image: result?.waveform)
                .frame(height: 130)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 250)
        .background(Theme.panel)
        .overlay(alignment: .leading) { Rectangle().fill(Theme.hairline).frame(width: 1) }
        .task(id: key) {
            try? await Task.sleep(for: .milliseconds(model.isPlaying ? 10 : 70))
            guard !Task.isCancelled else { return }
            if let r = await model.computeScopes(at: key.time), !Task.isCancelled { result = r }
        }
    }

    private func label(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text)
            Spacer()
            Text(detail).font(.system(size: 9.5)).foregroundStyle(Theme.textFaint)
        }
    }
}
