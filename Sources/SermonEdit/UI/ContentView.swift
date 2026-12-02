import AVKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: EditorModel
    @State private var showExport = false

    var body: some View {
        Group {
            if model.hasVideo {
                editor
            } else {
                WelcomeView()
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            Task { await model.open(url) }
            return true
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    presentOpenPanel(model: model)
                } label: { Label("Open", systemImage: "folder") }
                Button {
                    showExport = true
                } label: { Label("Export", systemImage: "square.and.arrow.up") }
                .disabled(!model.hasVideo)
            }
        }
        .navigationTitle(model.sourceURL?.lastPathComponent ?? "SermonEdit")
        .sheet(isPresented: $showExport) { ExportSheet() }
        .alert("SermonEdit",
               isPresented: Binding(get: { model.alertMessage != nil }, set: { if !$0 { model.alertMessage = nil } })) {
            Button("OK") { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }

    private var editor: some View {
        HSplitView {
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    PlayerView(player: model.player)
                        .background(Color.black)
                    if model.compareOriginal {
                        Text("ORIGINAL")
                            .font(.caption.bold())
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.orange, in: Capsule())
                            .padding(10)
                    }
                    if let status = model.audioStatus {
                        Text(status)
                            .font(.caption)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.thinMaterial, in: Capsule())
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .topTrailing)
                    }
                }
                .frame(minHeight: 300)
                TransportBar()
                Divider()
                EditTimeline()
                    .frame(height: 118)
                EditBar()
            }
            .frame(minWidth: 640)

            InspectorView()
                .frame(minWidth: 330, idealWidth: 370, maxWidth: 480)
        }
    }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.controlsStyle = .none
        v.videoGravity = .resizeAspect
        v.player = player
        return v
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player { nsView.player = player }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "film.stack")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.secondary)
            Text("SermonEdit")
                .font(.largeTitle.bold())
            Text("Drop a sermon recording here, or open one to start.")
                .foregroundStyle(.secondary)
            Button("Open Video…") { presentOpenPanel(model: model) }
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            VStack(alignment: .leading, spacing: 6) {
                Label("Your edits are saved automatically and come back when you reopen the same file.", systemImage: "checkmark.circle")
                Label("Save a “Look” once, set it as the default, and every new sermon starts with it.", systemImage: "wand.and.stars")
                Label("Space plays/pauses · ←/→ step a frame · I/O set start/end · X marks a cut · C compares with the original", systemImage: "keyboard")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.top, 12)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct TransportBar: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        HStack(spacing: 10) {
            Group {
                Button { model.seek(to: model.project.trimStart) } label: { Image(systemName: "backward.end.fill") }
                    .help("Go to start")
                Button { model.step(seconds: -5) } label: { Image(systemName: "gobackward.5") }
                    .help("Back 5 seconds (J)")
                Button { model.stepFrames(-1) } label: { Image(systemName: "chevron.left") }
                    .help("Previous frame (←)")
                Button { model.togglePlay() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").frame(width: 20)
                }
                .help("Play / Pause (Space)")
                Button { model.stepFrames(1) } label: { Image(systemName: "chevron.right") }
                    .help("Next frame (→)")
                Button { model.step(seconds: 5) } label: { Image(systemName: "goforward.5") }
                    .help("Forward 5 seconds (L)")
            }
            .buttonStyle(.borderless)
            .font(.title3)

            Text("\(EditMath.formatTime(model.currentTime, showFrames: true, fps: model.frameRate)) / \(EditMath.formatTime(model.duration))")
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)

            Spacer()

            Toggle("Skip removed parts", isOn: $model.skipRemovedParts)
                .toggleStyle(.checkbox)
                .help("While playing, jump over cuts and anything outside the start/end points.")

            Text("Hold to compare")
                .font(.callout)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(model.compareOriginal ? Color.orange.opacity(0.8) : Color.secondary.opacity(0.15), in: Capsule())
                .onLongPressGesture(minimumDuration: 0, pressing: { model.compareOriginal = $0 }, perform: {})
                .help("Hold to see the original picture (or press C to toggle)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
