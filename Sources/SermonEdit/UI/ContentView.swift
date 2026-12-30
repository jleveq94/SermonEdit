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
            if OutroLibrary.isImage(url), model.hasVideo {
                model.addOutro(imageAt: url)       // a logo: add it as the outro
            } else {
                Task { await model.open(url) }
            }
            return true
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                BrandMark(height: 18)
                    .padding(.horizontal, 4)
                    .help("SermonEdit")
            }
            ToolbarItem(placement: .navigation) {
                Menu {
                    Button("New Project from Video…") { presentNewProjectPanel(model: model) }
                    Button("Open Project…") { presentOpenProjectPanel(model: model) }
                    if !model.recentProjects.isEmpty {
                        Divider()
                        ForEach(model.recentProjects.prefix(6), id: \.self) { url in
                            Button(url.deletingPathExtension().lastPathComponent) {
                                Task { await model.openProject(at: url) }
                            }
                        }
                    }
                } label: {
                    Label("Projects", systemImage: "folder")
                }
                .help("New project (⌘N), open a project (⌘O) or a recent one")
            }
            ToolbarItem(placement: .navigation) {
                Button { model.save() } label: {
                    Label("Save", systemImage: model.projectURL == nil ? "square.and.arrow.down" : "checkmark.circle")
                }
                .disabled(!model.hasVideo)
                .help(model.projectURL == nil ? "Save as a project (⌘S)" : "Saved automatically to \(model.projectURL!.lastPathComponent) (⌘S)")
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
        .navigationTitle(model.windowTitle)
        .sheet(isPresented: $showExport) { ExportSheet() }
        .sheet(isPresented: $model.showColorMatch) { ColorMatchWizard() }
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
                HStack(spacing: 0) {
                    ViewerArea()
                    if model.showScopes {
                        ScopesPanel()
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(minHeight: 300)
                .animation(.easeOut(duration: 0.2), value: model.showScopes)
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
            Theme.viewerSurround     // neutral, so it doesn't tint how skin tones look
            PlayerView(player: model.player)
                .overlay { OutroOverlay() }
                .overlay { PickOverlay() }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.hairline, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .shadow(color: .black.opacity(0.4), radius: 12, y: 4)

            HStack(spacing: 8) {
                if let pick = model.colorPick {
                    PickBanner(target: pick)
                } else if model.outroTime != nil {
                    Badge(text: "OUTRO", icon: "play.rectangle.on.rectangle", color: Theme.accent, filled: true)
                } else if model.compareOriginal {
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

/// Instruction shown while the white-balance eyedropper is active.
struct PickBanner: View {
    @EnvironmentObject var model: EditorModel
    let target: WhiteBalanceMath.Target

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "eyedropper.halffull").font(.system(size: 11, weight: .bold))
            Text(target == .skin ? "Click the speaker's forehead or cheek" : "Click something white or grey")
                .font(.system(size: 11.5, weight: .semibold))
            Button("Cancel") { model.cancelColorPick() }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Capsule().fill(Color.black.opacity(0.18)))
        }
        .foregroundStyle(Theme.onAccent)
        .padding(.leading, 11).padding(.trailing, 5).padding(.vertical, 5)
        .background(Capsule().fill(Theme.accent))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
    }
}

/// Click target for the eyedropper, laid exactly over the visible picture.
struct PickOverlay: View {
    @EnvironmentObject var model: EditorModel
    @State var hoverPoint: CGPoint?

    var body: some View {
        GeometryReader { geo in
            let rect = pictureRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                if model.colorPick != nil {
                    Color.black.opacity(0.001)       // hit-testable but invisible
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let p): hoverPoint = p; NSCursor.crosshair.set()
                            case .ended: hoverPoint = nil; NSCursor.arrow.set()
                            }
                        }
                        .onTapGesture(coordinateSpace: .local) { loc in
                            guard rect.contains(loc) else { return }
                            let pt = CGPoint(x: (loc.x - rect.minX) / rect.width, y: (loc.y - rect.minY) / rect.height)
                            NSCursor.arrow.set()
                            Task { await model.pickColor(at: pt) }
                        }
                    if let h = hoverPoint, rect.contains(h) {
                        // Shows the size of the area that will be measured.
                        let side = max(8, rect.height * 0.022)
                        RoundedRectangle(cornerRadius: 2)
                            .stroke(Color.white, lineWidth: 1.5)
                            .shadow(color: .black.opacity(0.8), radius: 1.5)
                            .frame(width: side, height: side)
                            .position(h)
                            .allowsHitTesting(false)
                    }
                }
                if let p = model.lastPickPoint {
                    Circle()
                        .stroke(Theme.accent, lineWidth: 2)
                        .frame(width: 22, height: 22)
                        .shadow(color: .black.opacity(0.7), radius: 2)
                        .position(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .animation(.easeOut(duration: 0.25), value: model.lastPickPoint)
    }

    /// The aspect-fit rectangle the video occupies inside the player view.
    private func pictureRect(in size: CGSize) -> CGRect {
        guard let n = model.info?.naturalSize, n.width > 0, n.height > 0, size.width > 0, size.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let scale = min(size.width / n.width, size.height / n.height)
        let w = n.width * scale, h = n.height * scale
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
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
        .foregroundStyle(filled ? Theme.onAccent : color)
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
                IconButton(icon: "waveform.path.ecg.rectangle", size: 13, isActive: model.showScopes,
                           help: model.showScopes ? "Hide scopes" : "Show scopes (vectorscope and waveform)") {
                    model.showScopes.toggle()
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
                .foregroundStyle(Theme.onAccent)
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
        .foregroundStyle(model.compareOriginal ? Theme.onAccent : (hovering ? Theme.text : Theme.textDim))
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
            VStack(spacing: 18) {
                EmblemView()
                    .frame(height: 112)
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                Wordmark(size: 60)
                Text("Polish every sermon, every week")
                    .font(Brand.sans(15))
                    .tracking(0.6)
                    .foregroundStyle(Theme.textDim)
            }

            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 14) {
                    Image(systemName: "arrow.down.to.line.compact")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(dropHover ? Theme.accent : Theme.textFaint)
                    Text("Drop a recording or project here")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textDim)
                    Button {
                        presentNewProjectPanel(model: model)
                    } label: {
                        Label("New Project from Video…", systemImage: "plus.rectangle.on.folder")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    Button {
                        presentOpenProjectPanel(model: model)
                    } label: {
                        Label("Open Project…", systemImage: "folder")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                .frame(width: 330, height: 230)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
                        .foregroundStyle(dropHover ? Theme.accent : Theme.hairlineStrong)
                )
                .onHover { dropHover = $0 }

                RecentProjectsList()
                    .frame(width: 330, height: 230)
            }

            HStack(spacing: 22) {
                shortcut("Space", "Play / pause")
                shortcut("I", "Start")
                shortcut("O", "End")
                shortcut("X", "Cut")
                shortcut("C", "Compare")
            }
            .padding(.top, 4)

            Spacer()
            Text("Each sermon is a project. Once saved, it saves itself as you work. Save a Look once and every new project starts with it.")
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


/// Recently opened projects, on the welcome screen.
struct RecentProjectsList: View {
    @EnvironmentObject var model: EditorModel
    @State private var hovered: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("RECENT PROJECTS")
                .font(Theme.sectionTitle)
                .tracking(1.6)
                .foregroundStyle(Theme.textDim)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            if model.recentProjects.isEmpty {
                Spacer()
                Text("Projects you save appear here.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textFaint)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.recentProjects, id: \.self) { url in
                            Button {
                                Task { await model.openProject(at: url) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "film")
                                        .foregroundStyle(Theme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(url.deletingPathExtension().lastPathComponent)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(Theme.text)
                                            .lineLimit(1)
                                        Text(modified(url))
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Theme.textFaint)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(hovered == url ? Theme.raised : Color.clear)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { hovered = $0 ? url : (hovered == url ? nil : hovered) }
                            .help(url.path)
                        }
                    }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func modified(_ url: URL) -> String {
        guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
            return url.deletingLastPathComponent().lastPathComponent
        }
        return "Edited " + date.formatted(.relative(presentation: .named))
    }
}
