import AppKit
import AVKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: EditorModel
    @State var showExport = false

    var body: some View {
        Group {
            if model.hasVideo {
                editor
            } else {
                WelcomeView()
            }
        }
        .background(Theme.window)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            Task { await model.open(url) }
            return true
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    presentOpenPanel(model: model)
                } label: { Label("Open", systemImage: "folder") }
                .help("Open a recording (⌘O)")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showExport = true
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!model.hasVideo)
                .help("Export the finished video and podcast audio")
            }
        }
        .navigationTitle(model.sourceURL?.deletingPathExtension().lastPathComponent ?? "SermonEdit")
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
                ViewerArea()
                    .frame(minHeight: 300)
                TransportBar()
                Rectangle().fill(Theme.hairline).frame(height: 1)
                VStack(spacing: 0) {
                    EditBar()
                    EditTimeline()
                        .frame(height: 150)
                }
                .background(Theme.panel)
            }
            .frame(minWidth: 680)
            .background(Theme.window)

            InspectorView()
                .frame(minWidth: 340, idealWidth: 380, maxWidth: 500)
                .background(Theme.panel)
        }
    }
}

// MARK: - Viewer

struct ViewerArea: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        ZStack(alignment: .top) {
            Theme.window
            PlayerView(player: model.player)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.hairline, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .shadow(color: .black.opacity(0.4), radius: 12, y: 4)

            HStack(spacing: 8) {
                if model.compareOriginal {
                    Badge(text: "ORIGINAL", icon: "eye", color: Theme.accent, filled: true)
                }
                Spacer()
                if let status = model.audioStatus {
                    Badge(text: status, icon: "waveform", color: Theme.text, filled: false)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
        }
    }
}

struct Badge: View {
    let text: String
    let icon: String
    let color: Color
    let filled: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 9.5, weight: .bold))
            Text(text).font(.system(size: 10.5, weight: .semibold)).tracking(filled ? 0.8 : 0)
        }
        .foregroundStyle(filled ? Color.black.opacity(0.85) : color)
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(Capsule().fill(filled ? AnyShapeStyle(color) : AnyShapeStyle(.ultraThinMaterial)))
        .overlay(Capsule().stroke(Color.white.opacity(filled ? 0 : 0.12), lineWidth: 1))
    }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.controlsStyle = .none
        v.videoGravity = .resizeAspect
        v.player = player
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.black.cgColor
        return v
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player { nsView.player = player }
    }
}

// MARK: - Transport

struct TransportBar: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        HStack(spacing: 0) {
            // Timecode
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(EditMath.timecode(model.currentTime, fps: model.frameRate))
                    .font(.system(size: 19, weight: .medium, design: .monospaced))
                    .foregroundStyle(model.isPlaying ? Theme.accent : Theme.text)
                Text(EditMath.timecode(model.duration, fps: model.frameRate))
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(Theme.textFaint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Transport controls
            HStack(spacing: 4) {
                IconButton(icon: "backward.end.fill", size: 12, help: "Go to start") { model.seek(to: model.project.trimStart) }
                IconButton(icon: "gobackward.5", size: 14, help: "Back 5 seconds (J)") { model.step(seconds: -5) }
                IconButton(icon: "backward.frame.fill", size: 12, help: "Previous frame (←)") { model.stepFrames(-1) }
                PlayButton(isPlaying: model.isPlaying) { model.togglePlay() }
                    .padding(.horizontal, 6)
                IconButton(icon: "forward.frame.fill", size: 12, help: "Next frame (→)") { model.stepFrames(1) }
                IconButton(icon: "goforward.5", size: 14, help: "Forward 5 seconds (L)") { model.step(seconds: 5) }
                IconButton(icon: "forward.end.fill", size: 12, help: "Go to end") {
                    model.seek(to: max(0, (model.project.trimEnd ?? model.duration) - 0.5))
                }
            }

            // Right side: view options + meter
            HStack(spacing: 6) {
                IconButton(icon: "scissors", size: 12, isActive: model.skipRemovedParts,
                           help: model.skipRemovedParts ? "Skipping removed parts while playing (click to play everything)"
                                                        : "Playing everything (click to skip removed parts)") {
                    model.skipRemovedParts.toggle()
                }
                CompareButton()
                LevelMeterView(meter: model.audio.meter, thickness: 4)
                    .frame(width: 90)
                    .padding(.leading, 6)
                    .help("Output level")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Theme.window)
    }
}

struct PlayButton: View {
    let isPlaying: Bool
    let action: () -> Void
    @State var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.85))
                .offset(x: isPlaying ? 0 : 1.5)
                .frame(width: 40, height: 40)
                .background(
                    Circle().fill(LinearGradient(colors: [Theme.accent, Theme.accentDeep], startPoint: .top, endPoint: .bottom))
                )
                .overlay(Circle().stroke(Color.white.opacity(hovering ? 0.35 : 0.15), lineWidth: 1))
                .shadow(color: Theme.accent.opacity(hovering ? 0.45 : 0.25), radius: hovering ? 10 : 6)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Play / Pause (Space)")
    }
}

/// Press and hold to see the original; click toggles with C as well.
struct CompareButton: View {
    @EnvironmentObject var model: EditorModel
    @State var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "rectangle.lefthalf.inset.filled")
                .font(.system(size: 11, weight: .semibold))
            Text("Compare")
                .font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(model.compareOriginal ? Color.black.opacity(0.85) : (hovering ? Theme.text : Theme.textDim))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(model.compareOriginal ? Theme.accent : (hovering ? Theme.raised : Color.clear)))
        .overlay(Capsule().stroke(Theme.hairline, lineWidth: model.compareOriginal ? 0 : 1))
        .contentShape(Capsule())
        .onHover { hovering = $0 }
        .onLongPressGesture(minimumDuration: 0, pressing: { model.compareOriginal = $0 }, perform: {})
        .help("Hold to see the original picture (or press C to toggle)")
    }
}

// MARK: - Welcome

struct WelcomeView: View {
    @EnvironmentObject var model: EditorModel
    @State var dropHover = false

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            VStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 112, height: 112)
                    .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
                Text("SermonEdit")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(Theme.text)
                Text("Brighten, color and polish the sound of your sermon recordings.")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textDim)
            }

            VStack(spacing: 14) {
                Image(systemName: "arrow.down.to.line.compact")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(dropHover ? Theme.accent : Theme.textFaint)
                Text("Drop a recording here")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textDim)
                Button {
                    presentOpenPanel(model: model)
                } label: {
                    Label("Open Video…", systemImage: "folder")
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
            .frame(width: 460, height: 190)
            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
                    .foregroundStyle(dropHover ? Theme.accent : Theme.hairlineStrong)
            )
            .onHover { dropHover = $0 }

            HStack(spacing: 22) {
                shortcut("Space", "Play / pause")
                shortcut("I", "Start")
                shortcut("O", "End")
                shortcut("X", "Cut")
                shortcut("C", "Compare")
            }
            .padding(.top, 4)

            Spacer()
            Text("Edits are saved automatically. Save a Look once and every new sermon starts with it.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textFaint)
                .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func shortcut(_ key: String, _ label: String) -> some View {
        HStack(spacing: 6) {
            KeyCap(key)
            Text(label).font(.system(size: 11.5)).foregroundStyle(Theme.textDim)
        }
    }
}
