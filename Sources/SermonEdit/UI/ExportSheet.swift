import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ExportSheet: View {
    @EnvironmentObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let e = $model.project.export
        let state = model.exportState
        VStack(alignment: .leading, spacing: 14) {
            Text("Export").font(.title2.bold())

            Panel(title: "Video", systemImage: "film") {
                Toggle("Export video", isOn: e.exportVideo)
                if model.project.export.exportVideo {
                    Picker("Format", selection: e.format) {
                        ForEach(ExportFormat.allCases) { Text($0.label).tag($0) }
                    }
                    if model.project.export.format != .prores {
                        Picker("Quality", selection: e.quality) {
                            ForEach(ExportQuality.allCases) { Text($0.label).tag($0) }
                        }
                    }
                    Picker("Loudness", selection: e.videoLoudness) {
                        ForEach(LoudnessTarget.allCases) { Text($0.label).tag($0) }
                    }
                    HelpText(summary)
                }
            }

            Panel(title: "Audio only (podcast)", systemImage: "headphones") {
                Toggle("Also export an audio file", isOn: e.exportAudioOnly)
                if model.project.export.exportAudioOnly {
                    Picker("Loudness", selection: e.audioOnlyLoudness) {
                        ForEach(LoudnessTarget.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("File type", selection: e.audioOnlyFormat) {
                        ForEach(AudioFileFormat.allCases) { Text($0.label).tag($0) }
                    }
                    if model.project.export.audioOnlyFormat == .mp3 {
                        Picker("MP3 quality", selection: e.mp3Quality) {
                            ForEach(MP3Quality.allCases) { Text($0.label).tag($0) }
                        }
                    }
                    HelpText("MP3 is accepted everywhere (Apple Podcasts, Spotify, church websites). Mono is ideal for a single speaker and halves the file size.")
                }
            }

            if state.isRunning {
                VStack(alignment: .leading, spacing: 6) {
                    Text(state.phase)
                    ProgressView(value: state.progress)
                }
            } else if let msg = state.message {
                HStack {
                    Text(msg)
                    Spacer()
                    if !state.finishedFiles.isEmpty {
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting(state.finishedFiles)
                        }
                    }
                }
            }

            HStack {
                if state.isRunning {
                    Button("Cancel Export") { model.cancelExport() }
                } else {
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                Spacer()
                Button("Export…") { chooseDestinationsAndExport() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canExport || (!model.project.export.exportVideo && !model.project.export.exportAudioOnly))
            }
            if !model.canExport && !state.isRunning {
                HelpText("Waiting for the audio to finish preparing…")
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private var summary: String {
        guard let info = model.info else { return "" }
        let s = model.project.export
        let w = Int(info.naturalSize.width), h = Int(info.naturalSize.height)
        let dur = model.outputDuration
        let base = "\(w)×\(h), \(String(format: "%.2f", info.frameRate)) fps, \(EditMath.formatTime(dur)) long."
        if s.format == .prores {
            return base + " ProRes is a near-lossless master for archiving — files are very large."
        }
        let bitrate = Exporter.videoBitrate(format: s.format, quality: s.quality, size: info.naturalSize, fps: info.frameRate)
        let gb = (Double(bitrate) + 320_000) / 8 * dur / 1_000_000_000
        return base + String(format: " About %.1f GB at %.0f Mbps. Same resolution as the original — nothing is scaled.", gb, Double(bitrate) / 1_000_000)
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
