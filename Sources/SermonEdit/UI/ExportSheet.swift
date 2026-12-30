import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ExportSheet: View {
    @EnvironmentObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let e = $model.project.export
        let s = model.project.export
        let state = model.exportState

        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "square.and.arrow.up.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent.opacity(0.14)))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Export").font(Theme.heading(21)).foregroundStyle(Theme.text)
                    Text("\(model.sourceURL?.deletingPathExtension().lastPathComponent ?? "Sermon") · \(EditMath.timecode(model.outputDuration, fps: model.frameRate))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textFaint)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }

            if state.isRunning {
                ExportProgressView(state: state)
                    .padding(20)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusArea(state)

                    // Video
                    Card {
                        cardHeader("Video", icon: "film", isOn: e.exportVideo)
                        if s.exportVideo {
                            HStack(spacing: 8) {
                                ForEach(ExportFormat.allCases) { f in
                                    FormatTile(title: f.shortTitle, subtitle: f.shortSubtitle, icon: f.icon,
                                               selected: s.format == f) {
                                        model.project.export.format = f
                                    }
                                }
                            }
                            if let info = model.info {
                                PickerRow(title: "Resolution", selection: e.resolution,
                                          items: ExportResolution.choices(for: info.naturalSize),
                                          tag: { $0 }, label: { $0.label(for: info.naturalSize) })
                                if info.frameRate > 31 {
                                    HStack {
                                        Text("Frame Rate")
                                            .font(Theme.label)
                                            .foregroundStyle(Theme.text.opacity(0.85))
                                        Spacer()
                                        Toggle(String(format: "Halve to %.0f fps (smaller file)", info.frameRate / 2), isOn: e.limitFrameRate)
                                            .toggleStyle(.checkbox)
                                            .font(.system(size: 12))
                                            .foregroundStyle(Theme.text)
                                    }
                                }
                            }
                            if s.format != .prores {
                                PickerRow(title: "Quality", selection: e.quality, items: ExportQuality.allCases,
                                          tag: { $0 }, label: { $0.label })
                            }
                            if !isSmallForWeb {
                                HStack {
                                    Spacer()
                                    Button {
                                        useSmallForWeb()
                                    } label: {
                                        Label("Use Smallest Good-Quality Settings", systemImage: "arrow.down.right.and.arrow.up.left")
                                    }
                                    .buttonStyle(SecondaryButtonStyle())
                                    .help("HEVC, 1080p (or the recording's size if smaller), Small file quality, and 30 fps at most: ideal for YouTube and church websites")
                                }
                            }
                            PickerRow(title: "Loudness", selection: e.videoLoudness, items: LoudnessTarget.allCases,
                                      tag: { $0 }, label: { $0.label })
                            summaryRow
                        }
                    }

                    // Audio only
                    Card {
                        cardHeader("Audio Only (Podcast)", icon: "headphones", isOn: e.exportAudioOnly)
                        if s.exportAudioOnly {
                            HStack(spacing: 8) {
                                ForEach(AudioFileFormat.allCases) { f in
                                    FormatTile(title: f.rawValue.uppercased(), subtitle: f.shortSubtitle, icon: f.icon,
                                               selected: s.audioOnlyFormat == f) {
                                        model.project.export.audioOnlyFormat = f
                                    }
                                }
                            }
                            if s.audioOnlyFormat == .mp3 {
                                PickerRow(title: "MP3 Quality", selection: e.mp3Quality, items: MP3Quality.allCases,
                                          tag: { $0 }, label: { $0.label })
                            }
                            PickerRow(title: "Loudness", selection: e.audioOnlyLoudness, items: LoudnessTarget.allCases,
                                      tag: { $0 }, label: { $0.label })
                            HelpText("MP3 is accepted everywhere (Apple Podcasts, Spotify, church websites). Mono is ideal for a single speaker and halves the file size.")
                        }
                    }

                }
                .padding(20)
            }
            }   // not exporting

            // Footer
            HStack(spacing: 10) {
                if state.isRunning {
                    Button("Cancel Export") { model.cancelExport() }
                        .buttonStyle(SecondaryButtonStyle())
                } else {
                    Button("Close") { dismiss() }
                        .buttonStyle(SecondaryButtonStyle())
                        .keyboardShortcut(.cancelAction)
                }
                Spacer()
                if !model.canExport && !state.isRunning {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Preparing audio…").font(.system(size: 11)).foregroundStyle(Theme.textDim)
                    }
                }
                Button {
                    chooseDestinationsAndExport()
                } label: {
                    Label("Export…", systemImage: "arrow.down.doc")
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canExport || (!s.exportVideo && !s.exportAudioOnly))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(Theme.window.opacity(0.6))
            .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
        .frame(width: 600, height: 700)
        .background(Theme.panel)
        .onAppear {
            // A size chosen for a bigger recording: fall back to the recording's own size.
            if let info = model.info, !ExportResolution.choices(for: info.naturalSize).contains(model.project.export.resolution) {
                model.project.export.resolution = .original
            }
        }
    }

    // MARK: Pieces

    private func cardHeader(_ title: String, icon: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isOn.wrappedValue ? Theme.accent : Theme.textFaint)
                .frame(width: 16)
            Text(title.uppercased())
                .font(Theme.sectionTitle)
                .tracking(0.9)
                .foregroundStyle(isOn.wrappedValue ? Theme.text : Theme.textDim)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Theme.accent)
        }
    }

    private var summaryRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle").foregroundStyle(Theme.textFaint).font(.system(size: 11))
            HelpText(summary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.well))
    }

    @ViewBuilder
    private func statusArea(_ state: ExportState) -> some View {
        if state.isRunning {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(state.phase).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                    Spacer()
                    Text(String(format: "%.0f%%", state.progress * 100))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.well)
                        Capsule()
                            .fill(LinearGradient(colors: [Theme.accentDeep, Theme.accent], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(6, geo.size.width * state.progress))
                    }
                }
                .frame(height: 6)
                .animation(.linear(duration: 0.2), value: state.progress)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.raised.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.accent.opacity(0.35), lineWidth: 1))
        } else if let msg = state.message {
            let ok = !state.finishedFiles.isEmpty
            HStack(spacing: 10) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(ok ? Theme.trim : Theme.danger)
                Text(msg)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if ok {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(state.finishedFiles)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill((ok ? Theme.trim : Theme.danger).opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke((ok ? Theme.trim : Theme.danger).opacity(0.3), lineWidth: 1))
        }
    }

    private var summary: String {
        guard let info = model.info else { return "" }
        let s = model.project.export
        let out = s.output(for: (info.naturalSize, info.frameRate, info.minFrameDuration))
        let dur = model.outputDuration + model.outroDuration
        let scaled = out.size != info.naturalSize
        let size = "\(Int(out.size.width))×\(Int(out.size.height)), \(String(format: "%.0f", out.fps)) fps, \(EditMath.formatTime(dur)) long."
        if s.format == .prores {
            return size + " ProRes is a near-lossless master for archiving — files are very large."
        }
        let video = Exporter.videoBitrate(format: s.format, quality: s.quality, size: out.size, fps: out.fps)
        let bytes = Double(video + Exporter.audioBitrate(quality: s.quality)) / 8 * dur
        var text = size + " About \(Self.fileSize(bytes)) (\(String(format: "%.1f", Double(video) / 1_000_000)) Mbps)."
        if scaled { text += " Scaled down from \(Int(info.naturalSize.width))×\(Int(info.naturalSize.height)) with a sharp Lanczos filter." }
        if let b = model.project.outro {
            text += " Ends with the \(String(format: "%.0f", b.duration)) s outro “\(b.name)”."
        }
        if s.quality == .small {
            text += " YouTube re-compresses every upload, so a smaller file looks the same there and uploads much faster."
        }
        return text
    }

    static func fileSize(_ bytes: Double) -> String {
        bytes >= 1_000_000_000 ? String(format: "%.1f GB", bytes / 1_000_000_000)
                               : String(format: "%.0f MB", max(1, bytes / 1_000_000))
    }

    private var isSmallForWeb: Bool {
        let s = model.project.export, w = ExportSettings.smallForWeb
        let resOK: Bool = {
            guard let info = model.info else { return s.resolution == w.resolution }
            // When the recording is 1080p or smaller, "Same as recording" is just as small.
            return w.resolution.outputSize(for: info.naturalSize) == s.resolution.outputSize(for: info.naturalSize)
        }()
        let fpsOK = s.limitFrameRate || (model.info?.frameRate ?? 30) <= 31
        return s.format == w.format && s.quality == w.quality && resOK && fpsOK
    }

    private func useSmallForWeb() {
        let w = ExportSettings.smallForWeb
        model.project.export.format = w.format
        model.project.export.quality = w.quality
        model.project.export.resolution = model.info.map { ExportResolution.choices(for: $0.naturalSize).contains(w.resolution) } == false
            ? .original : w.resolution
        model.project.export.limitFrameRate = true
    }

    private func baseName() -> String {
        let name = model.sourceURL?.deletingPathExtension().lastPathComponent ?? "Sermon"
        return name + " (edited)"
    }

    private func chooseDestinationsAndExport() {
        let s = model.project.export
        var videoURL: URL?
        var audioURL: URL?
        let audioExt = s.audioOnlyFormat.fileExtension

        if s.exportVideo {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = baseName() + "." + s.format.fileExtension
            panel.allowedContentTypes = [s.format == .prores ? .quickTimeMovie : .mpeg4Movie]
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            videoURL = url
            if s.exportAudioOnly {
                audioURL = url.deletingPathExtension().appendingPathExtension(audioExt)
            }
        } else if s.exportAudioOnly {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = baseName() + "." + audioExt
            switch s.audioOnlyFormat {
            case .mp3: panel.allowedContentTypes = [.mp3]
            case .m4a: panel.allowedContentTypes = [.mpeg4Audio]
            case .wav: panel.allowedContentTypes = [.wav]
            }
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            audioURL = url
        }
        model.startExport(videoURL: videoURL, audioOnlyURL: audioURL)
    }
}

/// Selectable tile used for picking a file format.
struct FormatTile: View {
    let title: String
    let subtitle: String
    let icon: String
    let selected: Bool
    let action: () -> Void
    @State var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(selected ? Theme.accent : Theme.textDim)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12))
                        .foregroundStyle(selected ? Theme.accent : Theme.textFaint)
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textFaint)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(selected ? Theme.accent.opacity(0.1) : (hovering ? Theme.raisedHover : Theme.well))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? Theme.accent.opacity(0.8) : Theme.hairline, lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private extension ExportFormat {
    var shortTitle: String {
        switch self {
        case .hevc10: return "HEVC 10-bit"
        case .h264: return "H.264"
        case .prores: return "ProRes 422 HQ"
        }
    }
    var shortSubtitle: String {
        switch self {
        case .hevc10: return "Best for YouTube & web · .mp4"
        case .h264: return "Plays everywhere · .mp4"
        case .prores: return "Archive master · .mov, very large"
        }
    }
    var icon: String {
        switch self {
        case .hevc10: return "play.rectangle.fill"
        case .h264: return "globe"
        case .prores: return "archivebox.fill"
        }
    }
}

private extension AudioFileFormat {
    var shortSubtitle: String {
        switch self {
        case .mp3: return "Every podcast host"
        case .m4a: return "AAC 192 kbps"
        case .wav: return "24-bit lossless"
        }
    }
    var icon: String {
        switch self {
        case .mp3: return "waveform"
        case .m4a: return "music.note"
        case .wav: return "waveform.badge.magnifyingglass"
        }
    }
}


// MARK: - Live progress

/// What an export is doing right now: the frame being rendered, overall
/// progress, each step, and how long is left.
struct ExportProgressView: View {
    let state: ExportState

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 16) {
                livePicture

                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(Int(state.overall * 100))%")
                        .font(Brand.serif(40))
                        .monospacedDigit()
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(state.currentTitle + "…")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text(timing(now))
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textDim)
                    }
                    Spacer()
                }

                ProgressTrack(value: state.overall, height: 8)

                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(state.steps.enumerated()), id: \.element.id) { i, step in
                        stepRow(step, index: i)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.well))

                HelpText("You can switch to other apps while it exports. The Dock icon shows the progress, and SermonEdit lets you know when it’s done.")
            }
        }
    }

    private var livePicture: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            if let frame = state.preview {
                Image(decorative: frame, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                Text("\(EditMath.formatTime(state.previewTime)) / \(EditMath.formatTime(state.videoSeconds))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.6)))
                    .padding(10)
            } else {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.regular)
                    Text(state.steps.contains(where: \.isVideo) ? "The picture appears here once the video starts rendering"
                                                                : "Exporting the audio")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textDim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline, lineWidth: 1))
        .animation(.easeOut(duration: 0.3), value: state.previewTime)
    }

    @ViewBuilder
    private func stepRow(_ step: ExportStep, index i: Int) -> some View {
        let done = i < state.currentStep
        let current = i == state.currentStep
        HStack(spacing: 10) {
            ZStack {
                if done {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.trim)
                } else if current {
                    Circle().stroke(Theme.hairlineStrong, lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: max(0.03, state.progress))
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                } else {
                    Circle().stroke(Theme.hairlineStrong, lineWidth: 1.5)
                }
            }
            .font(.system(size: 14))
            .frame(width: 15, height: 15)
            Text(step.title)
                .font(.system(size: 12, weight: current ? .semibold : .regular))
                .foregroundStyle(done ? Theme.textDim : (current ? Theme.text : Theme.textFaint))
            Spacer()
            if current {
                Text("\(Int(state.progress * 100))%")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.accent)
            } else if done {
                Text("Done").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
        }
    }

    private func timing(_ now: Date) -> String {
        var parts = ["Elapsed \(EditMath.formatTime(state.elapsed(at: now)))"]
        if let left = state.remaining(at: now) {
            parts.append(left < 60 ? "less than a minute left" : "about \(Int((left / 60).rounded(.up))) min left")
        } else {
            parts.append("estimating time left")
        }
        if let speed = state.renderSpeed(at: now) {
            parts.append(String(format: "%.1f× real time", speed))
        }
        return parts.joined(separator: " · ")
    }
}

/// Thin rounded progress bar in the brand gold.
struct ProgressTrack: View {
    let value: Double
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.well)
                Capsule()
                    .fill(LinearGradient(colors: [Theme.accentDeep, Theme.accent], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
        .animation(.linear(duration: 0.25), value: value)
    }
}
