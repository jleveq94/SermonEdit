import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct InspectorView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case picture = "Picture", audio = "Audio", titles = "Titles", outro = "Outro", looks = "Looks"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .picture: return "camera.aperture"
            case .audio: return "waveform"
            case .titles: return "textformat"
            case .outro: return "play.rectangle.on.rectangle"
            case .looks: return "swatchpalette"
            }
        }
    }
    @State var tab: Tab = .picture

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Tab.allCases) { t in
                    TabButton(title: t.rawValue, icon: t.icon, selected: tab == t) {
                        withAnimation(.easeInOut(duration: 0.15)) { tab = t }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            Rectangle().fill(Theme.hairline).frame(height: 1)

            ScrollView {
                Group {
                    switch tab {
                    case .picture: PictureInspector()
                    case .audio: AudioInspector()
                    case .titles: TitlesInspector()
                    case .outro: OutroInspector()
                    case .looks: LooksInspector()
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.automatic)
        }
        .background(Theme.panel)
    }
}

struct TabButton: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
    @State var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: selected ? .semibold : .regular))
                Text(title)
                    .font(Brand.sans(11.5, weight: selected ? .semibold : .regular))
                    .tracking(0.4)
            }
            .foregroundStyle(selected ? Theme.accent : (hovering ? Theme.text : Theme.textDim))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(selected ? Theme.accent : Color.clear)
                    .frame(height: 2)
                    .padding(.horizontal, 14)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Row of small action buttons at the top of an inspector page.
struct InspectorActions<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        HStack(spacing: 8) { content }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

// MARK: - Picture

struct PictureInspector: View {
    @EnvironmentObject var model: EditorModel

    private var grade: VideoGrade { model.project.grade }

    var body: some View {
        let g = $model.project.grade
        let lightChanged = grade.exposure != 0 || grade.brightness != 0 || grade.contrast != 0
            || grade.highlights != 0 || grade.shadows != 0 || grade.blacks != 0
        let colorChanged = grade.temperature != 0 || grade.tint != 0 || grade.saturation != 1 || grade.vibrance != 0
        let wheelsChanged = !grade.lift.isNeutral || !grade.gamma.isNeutral || !grade.gain.isNeutral
        let detailChanged = grade.denoise != 0 || grade.sharpen != 0
        let wbChanged = !grade.whiteBalance.isNeutral

        VStack(alignment: .leading, spacing: 0) {
            InspectorActions {
                ToolButton("Auto Light", icon: "wand.and.rays") { Task { await model.autoLight() } }
                    .help("Sets exposure from the current frame (centre-weighted, where the speaker usually stands)")
                Spacer()
                ToolButton("Reset All", icon: "arrow.counterclockwise") { model.resetGrade() }
                    .disabled(!(wbChanged || lightChanged || colorChanged || wheelsChanged || detailChanged))
            }

            InspectorSection("Skin & White Balance", icon: "person.crop.circle", isOn: $model.project.sections.whiteBalance, isModified: wbChanged, onReset: {
                model.resetWhiteBalance()
            }) {
                WhiteBalanceControls()
            }

            InspectorSection("Light", icon: "sun.max", isOn: $model.project.sections.light, isModified: lightChanged, onReset: {
                model.project.grade.exposure = 0; model.project.grade.brightness = 0
                model.project.grade.contrast = 0; model.project.grade.highlights = 0
                model.project.grade.shadows = 0; model.project.grade.blacks = 0
            }) {
                AdjustSlider(title: "Exposure", value: g.exposure, range: -2...2,
                             format: { String(format: "%+.2f EV", $0) },
                             help: "Overall brightness, like opening the camera iris. Start here.")
                AdjustSlider(title: "Brightness", value: g.brightness, range: -1...1,
                             help: "Brightens the midtones (faces) without washing out blacks or clipping whites")
                AdjustSlider(title: "Contrast", value: g.contrast, range: -1...1)
                AdjustSlider(title: "Highlights", value: g.highlights, range: 0...1,
                             format: { String(format: "%.0f", -$0 * 100) },
                             help: "Brings back detail in bright areas such as stage lights or a white shirt")
                AdjustSlider(title: "Shadows", value: g.shadows, range: -1...1,
                             help: "Lifts or deepens dark areas")
                AdjustSlider(title: "Black Level", value: g.blacks, range: -1...1,
                             help: "Positive makes blacks deeper; negative lifts them for a softer look")
            }

            InspectorSection("Color", icon: "thermometer.medium", isOn: $model.project.sections.color, isModified: colorChanged, onReset: {
                model.project.grade.temperature = 0; model.project.grade.tint = 0
                model.project.grade.saturation = 1; model.project.grade.vibrance = 0
            }) {
                AdjustSlider(title: "Temperature", value: g.temperature, range: -100...100,
                             format: { String(format: "%+.0f", $0) },
                             help: "Negative = cooler / bluer, positive = warmer / more orange")
                AdjustSlider(title: "Tint", value: g.tint, range: -100...100,
                             format: { String(format: "%+.0f", $0) },
                             help: "Negative = greener, positive = more magenta")
                AdjustSlider(title: "Saturation", value: g.saturation, range: 0...2, defaultValue: 1,
                             format: { String(format: "%.0f%%", $0 * 100) })
                AdjustSlider(title: "Vibrance", value: g.vibrance, range: -1...1,
                             help: "Boosts dull colours more than skin tones")
            }

            InspectorSection("Color Wheels", icon: "circle.circle", isOn: $model.project.sections.wheels, isModified: wheelsChanged, onReset: {
                model.project.grade.lift = WheelValue()
                model.project.grade.gamma = WheelValue()
                model.project.grade.gain = WheelValue()
            }) {
                HStack(alignment: .top, spacing: 12) {
                    ColorWheel(title: "Shadows", value: g.lift)
                    ColorWheel(title: "Midtones", value: g.gamma)
                    ColorWheel(title: "Highlights", value: g.gain)
                }
                HelpText("Drag toward a colour to tint that range. The slider under each wheel brightens or darkens it. Double-click a wheel to centre it.")
            }

            InspectorSection("Detail", icon: "camera.filters", isOn: $model.project.sections.detail, isModified: detailChanged, onReset: {
                model.project.grade.denoise = 0; model.project.grade.sharpen = 0
            }) {
                AdjustSlider(title: "Noise Reduction", value: g.denoise, range: 0...1,
                             format: { String(format: "%.0f", $0 * 100) },
                             help: "Smooths grain that appears when dark footage is brightened")
                AdjustSlider(title: "Sharpen", value: g.sharpen, range: 0...1,
                             format: { String(format: "%.0f", $0 * 100) })
                HelpText("Processing is 16-bit and exports are 10-bit, so brightening won't cause banding. If you lift exposure a lot, add a little noise reduction.")
            }

            InspectorSection("LUT", icon: "cube", isOn: $model.project.sections.lut, isModified: grade.lutPath != nil, onReset: {
                model.project.grade.lutPath = nil
                model.project.grade.lutIntensity = 1
            }) {
                if let path = grade.lutPath {
                    HStack(spacing: 8) {
                        Image(systemName: "cube.fill").foregroundStyle(Theme.accent)
                        Text(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
                            .font(Theme.label)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        ToolButton("Change", icon: "folder") { chooseLUT() }
                    }
                    AdjustSlider(title: "Intensity", value: g.lutIntensity, range: 0...1, defaultValue: 1,
                                 format: { String(format: "%.0f%%", $0 * 100) })
                } else {
                    ToolButton("Load .cube LUT…", icon: "cube") { chooseLUT() }
                    HelpText("Optional ready-made colour look. The controls above are usually all you need.")
                }
            }
        }
    }

    private func chooseLUT() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            model.project.grade.lutPath = url.path
        }
    }
}

// MARK: - Titles

struct TitlesInspector: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorActions {
                ToolButton("Lower Third", icon: "rectangle.bottomthird.inset.filled") { model.addTitle(style: .lowerThird) }
                ToolButton("Centered", icon: "textformat.size") { model.addTitle(style: .centered) }
                Spacer()
            }

            if model.project.titles.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "captions.bubble")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(Theme.textFaint)
                    Text("No titles yet")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textDim)
                    HelpText("Titles are added at the playhead. Use them for the sermon title, speaker name or a scripture reference.")
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .padding(.horizontal, 24)
            }

            VStack(spacing: 10) {
                ForEach($model.project.titles) { $t in
                    TitleCard(title: $t)
                }
            }
            .padding(14)
        }
    }
}

struct TitleCard: View {
    @EnvironmentObject var model: EditorModel
    @Binding var title: TitleOverlay

    var body: some View {
        Card {
            HStack {
                Image(systemName: title.style == .lowerThird ? "rectangle.bottomthird.inset.filled" : "textformat.size")
                    .foregroundStyle(Theme.titleLane)
                Picker("", selection: $title.style) {
                    ForEach(TitleStyle.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                Spacer()
                IconButton(icon: "play.circle", size: 13, help: "Jump to this title") { model.seek(to: title.start + 0.6) }
                IconButton(icon: "trash", size: 12, help: "Delete title") { model.removeTitle(title.id) }
            }
            ProTextField(placeholder: "Title", text: $title.title, prominent: true)
            ProTextField(placeholder: "Second line (optional)", text: $title.subtitle)
            HStack(spacing: 8) {
                Text("Starts")
                    .font(Theme.label)
                    .foregroundStyle(Theme.textDim)
                Text(EditMath.formatTime(title.start, showFrames: true, fps: model.frameRate))
                    .font(Theme.mono)
                    .foregroundStyle(Theme.text)
                Spacer()
                ToolButton("Set to Playhead", icon: "arrow.down.to.line") { title.start = model.currentTime }
            }
            AdjustSlider(title: "Duration", value: $title.duration, range: 2...30, defaultValue: 8,
                         format: { String(format: "%.0f s", $0) })
        }
    }
}

struct ProTextField: View {
    let placeholder: String
    @Binding var text: String
    var prominent = false
    @FocusState private var focused: Bool

    init(placeholder: String, text: Binding<String>, prominent: Bool = false) {
        self.placeholder = placeholder
        self._text = text
        self.prominent = prominent
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: prominent ? 13 : 12, weight: prominent ? .semibold : .regular))
            .foregroundStyle(Theme.text)
            .focused($focused)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(focused ? Theme.accent.opacity(0.7) : Theme.hairline, lineWidth: 1))
    }
}

// MARK: - Looks (presets)

struct LooksInspector: View {
    @EnvironmentObject var model: EditorModel
    @State var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorSection("Save Current Look", icon: "square.and.arrow.down") {
                ProTextField(placeholder: "Name, e.g. “Sunday Main Camera”", text: $newName)
                HStack(spacing: 8) {
                    ToolButton("Save Look", icon: "plus") {
                        let n = newName.trimmingCharacters(in: .whitespaces)
                        guard !n.isEmpty else { return }
                        model.savePreset(named: n)
                        newName = ""
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    Spacer()
                    ToolButton("Use for New Sermons", icon: "star", tint: Theme.accent, prominent: true) {
                        model.savePreset(named: EditorModel.defaultPresetName)
                    }
                    .help("Every video you open for the first time will start with these picture and audio settings (including plugins)")
                }
                HelpText("Saves picture and audio settings, including Waves plugin settings. Trim, cuts and titles are not included.")
            }

            VStack(spacing: 8) {
                if model.presetNames.isEmpty {
                    HelpText("No saved looks yet.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(model.presetNames, id: \.self) { name in
                    LookRow(name: name)
                }
            }
            .padding(14)
        }
    }
}

struct LookRow: View {
    @EnvironmentObject var model: EditorModel
    let name: String
    @State var hovering = false

    private var isDefault: Bool { name == EditorModel.defaultPresetName }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(LinearGradient(colors: [Color(red: 1, green: 0.84, blue: 0.55), Color(red: 0.77, green: 0.36, blue: 0.41), Color(red: 0.27, green: 0.27, blue: 0.5)],
                                         startPoint: .top, endPoint: .bottom))
                Image(systemName: isDefault ? "star.fill" : "swatchpalette.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.9))
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(isDefault ? "Applied automatically to new videos" : "Picture + audio")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textFaint)
            }
            Spacer()
            Menu {
                Button("Apply Picture & Audio") { Task { await model.applyPreset(named: name) } }
                Button("Apply Picture Only") { Task { await model.applyPreset(named: name, sound: false) } }
                Button("Apply Audio Only") { Task { await model.applyPreset(named: name, picture: false) } }
                Divider()
                Button("Delete", role: .destructive) { model.deletePreset(named: name) }
            } label: {
                Text("Apply")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .foregroundStyle(Theme.accent)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(hovering ? Theme.raisedHover : Theme.raised.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.hairline, lineWidth: 1))
        .onHover { hovering = $0 }
    }
}

/// One-click white balance: the eyedroppers plus a plain-English readout.
struct WhiteBalanceControls: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        let wb = model.project.grade.whiteBalance
        let picking = model.colorPick
        VStack(alignment: .leading, spacing: 10) {
            Button {
                model.showColorMatch = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "person.crop.rectangle.badge.plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Color Match Wizard")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text(model.lastColorProfile.map { "Match to “\($0.name)” — same skin tones every week" }
                             ?? "Step-by-step skin tone match, saved for every week")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textDim)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textFaint)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.accent.opacity(0.1)))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.accent.opacity(0.45), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .disabled(!model.hasVideo)

            Text("OR PICK DIRECTLY")
                .font(.system(size: 9, weight: .semibold)).tracking(0.8)
                .foregroundStyle(Theme.textFaint)
            HStack(spacing: 8) {
                ToolButton(picking == .skin ? "Click a Face…" : "Pick Skin Tone", icon: "eyedropper.halffull",
                           tint: Theme.accent, prominent: true) {
                    picking == .skin ? model.cancelColorPick() : model.beginColorPick(.skin)
                }
                .help("Click, then click the speaker's forehead or cheek. Sets the colour so skin looks natural.")
                ToolButton(picking == .neutral ? "Click White…" : "Pick White", icon: "eyedropper") {
                    picking == .neutral ? model.cancelColorPick() : model.beginColorPick(.neutral)
                }
                .help("Click, then click something that should be pure white or grey — a shirt, paper or wall.")
                Spacer(minLength: 0)
            }
            .disabled(!model.hasVideo)

            HStack(spacing: 8) {
                Circle()
                    .fill(wb.isNeutral ? Theme.textFaint : Theme.trim)
                    .frame(width: 6, height: 6)
                Text(Self.describe(wb))
                    .font(.system(size: 11))
                    .foregroundStyle(wb.isNeutral ? Theme.textFaint : Theme.textDim)
                Spacer()
                if !wb.isNeutral {
                    Button("Undo") { model.resetWhiteBalance() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.accent)
                }
            }
            HelpText("Pause on a frame where the speaker faces the camera in their usual light, then pick. Use Temperature and Tint below to fine-tune to taste.")
        }
    }

    /// Plain-English summary of what the correction is doing.
    static func describe(_ wb: WhiteBalance) -> String {
        guard !wb.isNeutral else { return "As recorded — no correction" }
        var parts: [String] = []
        let warm = log2(wb.r / wb.b)          // > 0: picture made warmer
        let mag = log2(((wb.r + wb.b) / 2) / wb.g)   // > 0: picture made more magenta
        func strength(_ v: Double) -> String { abs(v) > 0.45 ? "much " : (abs(v) > 0.15 ? "" : "slightly ") }
        if abs(warm) > 0.03 { parts.append(strength(warm) + (warm > 0 ? "warmer" : "cooler")) }
        if abs(mag) > 0.03 { parts.append(strength(mag) + (mag > 0 ? "less green" : "less magenta")) }
        return parts.isEmpty ? "Balanced — tiny correction" : "Balanced — " + parts.joined(separator: ", ")
    }
}
