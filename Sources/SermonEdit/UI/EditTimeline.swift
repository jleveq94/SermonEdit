import SwiftUI

/// Whole-sermon timeline: thumbnails, removed regions, titles and playhead.
/// Click or drag to move the playhead. Zoom in for precise cuts.
struct EditTimeline: View {
    @EnvironmentObject var model: EditorModel
    @State private var zoom: Double = 1
    @State private var wasPlayingBeforeScrub = false
    @State private var scrubbing = false
    /// Keeps a zoomed view still while dragging.
    @State private var frozenStart: Double?

    private var visibleSpan: Double { max(model.duration / zoom, 1) }
    private var visibleStart: Double {
        guard zoom > 1.001 else { return 0 }
        return min(max(0, model.currentTime - visibleSpan / 2), max(0, model.duration - visibleSpan))
    }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let start = frozenStart ?? visibleStart, span = visibleSpan
                let x: (Double) -> CGFloat = { CGFloat(($0 - start) / span) * w }

                ZStack(alignment: .topLeading) {
                    // Thumbnails (only meaningful when fully zoomed out)
                    if zoom <= 1.001, !model.thumbnails.isEmpty {
                        HStack(spacing: 0) {
                            ForEach(model.thumbnails.indices, id: \.self) { i in
                                Image(decorative: model.thumbnails[i], scale: 1)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: w / CGFloat(model.thumbnails.count), height: h)
                                    .clipped()
                            }
                        }
                    } else {
                        Rectangle().fill(Color.secondary.opacity(0.15))
                    }

                    // Outside start/end
                    let inX = x(model.project.trimStart)
                    if inX > 0 {
                        Rectangle().fill(Color.black.opacity(0.65))
                            .frame(width: max(0, min(inX, w)), height: h)
                    }
                    let outT = model.project.trimEnd ?? model.duration
                    let outX = x(outT)
                    if outX < w {
                        Rectangle().fill(Color.black.opacity(0.65))
                            .frame(width: max(0, w - max(outX, 0)), height: h)
                            .offset(x: max(outX, 0))
                    }

                    // Cuts
                    ForEach(model.project.cuts) { cut in
                        let cx = x(cut.start), cw = x(cut.end) - cx
                        if cx + cw > 0 && cx < w {
                            Rectangle()
                                .fill(Color.red.opacity(0.45))
                                .overlay(Rectangle().stroke(Color.red, lineWidth: 1))
                                .frame(width: max(cw, 2), height: h)
                                .offset(x: cx)
                        }
                    }

                    // Pending cut
                    if let p = model.pendingCutStart {
                        let a = x(min(p, model.currentTime)), b = x(max(p, model.currentTime))
                        Rectangle()
                            .fill(Color.orange.opacity(0.35))
                            .frame(width: max(b - a, 2), height: h)
                            .offset(x: a)
                    }

                    // Titles
                    ForEach(model.project.titles) { t in
                        let tx = x(t.start), tw = x(t.start + t.duration) - tx
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.blue.opacity(0.85))
                            .frame(width: max(tw, 3), height: 6)
                            .offset(x: tx, y: 2)
                    }

                    // Start/End handles
                    marker(at: inX, color: .green, h: h)
                    marker(at: outX, color: .green, h: h)

                    // Playhead
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2, height: h)
                        .shadow(radius: 1)
                        .offset(x: x(model.currentTime) - 1)
                }
                .frame(width: w, height: h, alignment: .topLeading)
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
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))

            HStack {
                Text(EditMath.formatTime(frozenStart ?? visibleStart))
                Spacer()
                Image(systemName: "minus.magnifyingglass")
                Slider(value: $zoom, in: 1...60)
                    .frame(width: 140)
                    .help("Zoom the timeline for precise cuts")
                Image(systemName: "plus.magnifyingglass")
                Spacer()
                Text(EditMath.formatTime((frozenStart ?? visibleStart) + visibleSpan))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func marker(at x: CGFloat, color: Color, h: CGFloat) -> some View {
        Rectangle().fill(color).frame(width: 3, height: h).offset(x: x - 1.5)
    }
}

/// Buttons for start/end and cuts, plus the list of cuts.
struct EditBar: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button("Set Start (I)") { model.setTrimStart() }
                    .help("Everything before the playhead is removed")
                Button("Set End (O)") { model.setTrimEnd() }
                    .help("Everything after the playhead is removed")
                Button("Reset") { model.resetTrim() }
                Divider().frame(height: 18)
                if model.pendingCutStart == nil {
                    Button("Mark Cut Start (X)") { model.markCut() }
                        .help("Move to where the part to remove begins and press X, then move to where it ends and press X again")
                } else {
                    Button("Mark Cut End (X)") { model.markCut() }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    Button("Cancel") { model.cancelPendingCut() }
                }
                Spacer()
                Text("Final length: \(EditMath.formatTime(model.outputDuration))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if !model.project.cuts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.project.cuts) { cut in
                            HStack(spacing: 4) {
                                Button {
                                    model.seek(to: max(0, cut.start - 2))
                                } label: {
                                    Text("✂︎ \(EditMath.formatTime(cut.start)) – \(EditMath.formatTime(cut.end))")
                                }
                                .buttonStyle(.plain)
                                .help("Jump to just before this cut")
                                Button { model.removeCut(cut.id) } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain)
                                    .help("Restore this part")
                            }
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.red.opacity(0.18), in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
