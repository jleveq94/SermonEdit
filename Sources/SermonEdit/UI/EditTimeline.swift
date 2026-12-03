import SwiftUI

/// Whole-sermon timeline: ruler, thumbnail track, removed regions, titles lane
/// and playhead. Click or drag to move the playhead. Zoom in for precise cuts.
struct EditTimeline: View {
    @EnvironmentObject var model: EditorModel
    @State var wasPlayingBeforeScrub = false
    @State var scrubbing = false
    /// Keeps a zoomed view still while dragging.
    @State var frozenStart: Double?

    private let rulerHeight: CGFloat = 20
    private let titleLaneHeight: CGFloat = 14

    private var zoom: Double { model.timelineZoom }
    private var visibleSpan: Double { max(model.duration / zoom, 1) }
    private var visibleStart: Double {
        guard zoom > 1.001 else { return 0 }
        return min(max(0, model.currentTime - visibleSpan / 2), max(0, model.duration - visibleSpan))
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width - 32
            let totalH = geo.size.height - 10
            let trackH = totalH - rulerHeight - titleLaneHeight - 8
            let start = frozenStart ?? visibleStart
            let span = visibleSpan
            let x: (Double) -> CGFloat = { CGFloat(($0 - start) / span) * w }

            ZStack(alignment: .topLeading) {
                // Ruler
                Ruler(start: start, span: span, fps: model.frameRate)
                    .frame(width: w, height: rulerHeight)

                // Track
                track(width: w, height: trackH, x: x)
                    .offset(y: rulerHeight + 2)

                // Titles lane
                ZStack(alignment: .topLeading) {
                    Color.clear
                    ForEach(model.project.titles) { t in
                        let tx = x(t.start), tw = max(x(t.start + t.duration) - tx, 4)
                        if tx + tw > 0 && tx < w {
                            HStack(spacing: 3) {
                                Image(systemName: "textformat").font(.system(size: 7, weight: .bold))
                                if tw > 60 {
                                    Text(t.title).font(.system(size: 8.5, weight: .semibold)).lineLimit(1)
                                }
                            }
                            .foregroundStyle(Color.white.opacity(0.95))
                            .padding(.horizontal, 4)
                            .frame(width: tw, height: titleLaneHeight - 2, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Theme.titleLane.opacity(0.75)))
                            .clipped()
                            .offset(x: tx)
                        }
                    }
                }
                .frame(width: w, height: titleLaneHeight)
                .offset(y: rulerHeight + 2 + trackH + 4)

                // Playhead
                Playhead(height: totalH)
                    .offset(x: x(model.currentTime) - 6)
            }
            .frame(width: w, height: totalH, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !scrubbing {
                            scrubbing = true
                            frozenStart = start
                            wasPlayingBeforeScrub = model.isPlaying
                            if model.isPlaying { model.pause() }
                        }
                        let t = start + Double(min(max(g.location.x, 0), w) / w) * span
                        model.seek(to: t, exact: false)
                    }
                    .onEnded { g in
                        let t = start + Double(min(max(g.location.x, 0), w) / w) * span
                        model.seek(to: t, exact: true)
                        scrubbing = false
                        frozenStart = nil
                        if wasPlayingBeforeScrub { model.play() }
                    }
            )
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func track(width w: CGFloat, height h: CGFloat, x: @escaping (Double) -> CGFloat) -> some View {
        let inX = x(model.project.trimStart)
        let outX = x(model.project.trimEnd ?? model.duration)
        let endX = x(model.duration)

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5).fill(Theme.well)

            // Thumbnails (meaningful when zoomed out)
            if zoom <= 1.001, !model.thumbnails.isEmpty {
                HStack(spacing: 0) {
                    ForEach(model.thumbnails.indices, id: \.self) { i in
                        Image(decorative: model.thumbnails[i], scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: max(endX, 1) / CGFloat(model.thumbnails.count), height: h)
                            .clipped()
                    }
                }
                .opacity(0.9)
            } else {
                RoundedRectangle(cornerRadius: 5)
                    .fill(LinearGradient(colors: [Theme.raised, Theme.raised.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                    .frame(width: max(endX, 0))
            }

            // Outside start/end: dimmed
            if inX > 0 {
                Rectangle().fill(Color.black.opacity(0.68))
                    .frame(width: max(0, min(inX, w)), height: h)
            }
            if outX < w {
                Rectangle().fill(Color.black.opacity(0.68))
                    .frame(width: max(0, w - max(outX, 0)), height: h)
                    .offset(x: max(outX, 0))
            }

            // Cuts: red hatched blocks
            ForEach(model.project.cuts) { cut in
                let cx = x(cut.start), cw = max(x(cut.end) - cx, 2)
                if cx + cw > 0 && cx < w {
                    ZStack {
                        Rectangle().fill(Color.black.opacity(0.55))
                        Hatch().stroke(Theme.danger.opacity(0.55), lineWidth: 1)
                        Rectangle().stroke(Theme.danger, lineWidth: 1)
                        if cw > 26 {
                            Image(systemName: "scissors")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Theme.danger)
                        }
                    }
                    .frame(width: cw, height: h)
                    .clipped()
                    .offset(x: cx)
                }
            }

            // Pending cut
            if let p = model.pendingCutStart {
                let a = x(min(p, model.currentTime)), b = x(max(p, model.currentTime))
                Rectangle()
                    .fill(Theme.accent.opacity(0.28))
                    .overlay(Rectangle().stroke(Theme.accent, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    .frame(width: max(b - a, 2), height: h)
                    .offset(x: a)
            }

            // Start / end brackets
            TrimBracket(isStart: true).fill(Theme.trim)
                .frame(width: 9, height: h)
                .offset(x: inX)
            TrimBracket(isStart: false).fill(Theme.trim)
                .frame(width: 9, height: h)
                .offset(x: outX - 9)
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.hairline, lineWidth: 1))
    }

}

/// Zoom control shown in the edit bar.
struct TimelineZoom: View {
    @Binding var zoom: Double
    var body: some View {
        HStack(spacing: 6) {
            Button { zoom = 1 } label: {
                Text("FIT").font(.system(size: 9.5, weight: .bold)).tracking(0.6)
            }
            .buttonStyle(.plain)
            .foregroundStyle(zoom > 1.001 ? Theme.accent : Theme.textFaint)
            .help("Show the whole recording")
            Image(systemName: "minus.magnifyingglass").font(.system(size: 10))
            Slider(value: $zoom, in: 1...60).controlSize(.mini).frame(width: 100)
            Image(systemName: "plus.magnifyingglass").font(.system(size: 10))
        }
        .foregroundStyle(Theme.textDim)
        .help("Zoom the timeline for precise cuts")
    }
}

/// Time ruler with major/minor ticks.
struct Ruler: View {
    let start: Double
    let span: Double
    let fps: Double

    var body: some View {
        Canvas { ctx, size in
            let steps: [Double] = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600]
            let step = steps.first { size.width / CGFloat(span / $0) >= 80 } ?? 3600
            let minor = step / 5
            var t = (start / minor).rounded(.down) * minor
            while t <= start + span {
                let x = CGFloat((t - start) / span) * size.width
                let isMajor = abs((t / step).rounded() * step - t) < minor * 0.01
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x, y: size.height - (isMajor ? 8 : 4)))
                ctx.stroke(p, with: .color(isMajor ? Theme.textDim : Theme.textFaint.opacity(0.6)), lineWidth: 1)
                if isMajor && x + 40 < size.width + 20 {
                    let label = Text(EditMath.formatTime(t))
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(Theme.textFaint)
                    ctx.draw(label, at: CGPoint(x: x + 3, y: 1), anchor: .topLeading)
                }
                t += minor
            }
        }
    }
}

/// Amber playhead with a pointer at the top.
struct Playhead: View {
    let height: CGFloat
    var body: some View {
        ZStack(alignment: .top) {
            Rectangle()
                .fill(Theme.accent)
                .frame(width: 1.5, height: height)
                .shadow(color: .black.opacity(0.6), radius: 1.5)
            PlayheadHead()
                .fill(Theme.accent)
                .frame(width: 12, height: 11)
                .shadow(color: .black.opacity(0.5), radius: 1.5, y: 1)
        }
        .frame(width: 12, height: height)
        .allowsHitTesting(false)
    }
}

struct PlayheadHead: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY * 0.55))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY * 0.55))
        p.closeSubpath()
        return p
    }
}

/// "[" or "]" shaped handle for the start/end points.
struct TrimBracket: Shape {
    let isStart: Bool
    func path(in r: CGRect) -> Path {
        let t: CGFloat = 3, arm = r.width
        var p = Path()
        if isStart {
            p.addRoundedRect(in: CGRect(x: r.minX, y: r.minY, width: t, height: r.height), cornerSize: CGSize(width: 1, height: 1))
            p.addRect(CGRect(x: r.minX, y: r.minY, width: arm, height: t))
            p.addRect(CGRect(x: r.minX, y: r.maxY - t, width: arm, height: t))
        } else {
            p.addRoundedRect(in: CGRect(x: r.maxX - t, y: r.minY, width: t, height: r.height), cornerSize: CGSize(width: 1, height: 1))
            p.addRect(CGRect(x: r.maxX - arm, y: r.minY, width: arm, height: t))
            p.addRect(CGRect(x: r.maxX - arm, y: r.maxY - t, width: arm, height: t))
        }
        return p
    }
}

/// Diagonal hatching for removed regions.
struct Hatch: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let gap: CGFloat = 7
        var x = r.minX - r.height
        while x < r.maxX {
            p.move(to: CGPoint(x: x, y: r.maxY))
            p.addLine(to: CGPoint(x: x + r.height, y: r.minY))
            x += gap
        }
        return p
    }
}

/// Edit tools above the timeline: start/end, cuts, cut list, final length, zoom.
struct EditBar: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ToolButton("Start", icon: "arrow.right.to.line", key: "I") { model.setTrimStart() }
                    .help("Remove everything before the playhead")
                ToolButton("End", icon: "arrow.left.to.line", key: "O") { model.setTrimEnd() }
                    .help("Remove everything after the playhead")
                if model.project.trimStart > 0 || model.project.trimEnd != nil {
                    IconButton(icon: "arrow.uturn.backward", size: 11, help: "Clear start and end") { model.resetTrim() }
                }

                Rectangle().fill(Theme.hairlineStrong).frame(width: 1, height: 20).padding(.horizontal, 4)

                if model.pendingCutStart == nil {
                    ToolButton("Cut", icon: "scissors", key: "X") { model.markCut() }
                        .help("Press at the start of a part to remove, then again at its end")
                } else {
                    ToolButton("End Cut Here", icon: "scissors", key: "X", tint: Theme.accent, prominent: true) { model.markCut() }
                    IconButton(icon: "xmark", size: 11, help: "Cancel this cut") { model.cancelPendingCut() }
                }

                Spacer()

                TimelineZoom(zoom: $model.timelineZoom)
                    .padding(.trailing, 10)

                VStack(alignment: .trailing, spacing: 1) {
                    Text("FINAL LENGTH")
                        .font(.system(size: 8.5, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(Theme.textFaint)
                    Text(EditMath.timecode(model.outputDuration, fps: model.frameRate))
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.text)
                }
            }

            if !model.project.cuts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(model.project.cuts.enumerated()), id: \.element.id) { i, cut in
                            CutChip(index: i + 1, cut: cut)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }
}

struct CutChip: View {
    @EnvironmentObject var model: EditorModel
    let index: Int
    let cut: TimeSpan
    @State var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Text("\(index)")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.8))
                .frame(width: 15, height: 15)
                .background(Circle().fill(Theme.danger))
            Button {
                model.seek(to: max(0, cut.start - 2))
            } label: {
                Text("\(EditMath.formatTime(cut.start)) – \(EditMath.formatTime(cut.end))")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text.opacity(0.85))
            }
            .buttonStyle(.plain)
            .help("Jump to just before this cut")
            Button { model.removeCut(cut.id) } label: {
                Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(hovering ? Theme.text : Theme.textFaint)
            .help("Restore this part")
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(Theme.danger.opacity(hovering ? 0.2 : 0.12)))
        .overlay(Capsule().stroke(Theme.danger.opacity(0.35), lineWidth: 1))
        .onHover { hovering = $0 }
    }
}
