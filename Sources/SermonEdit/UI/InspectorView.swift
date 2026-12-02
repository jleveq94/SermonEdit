import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct InspectorView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case picture = "Picture", audio = "Audio", titles = "Titles", looks = "Looks"
        var id: String { rawValue }
    }
    @State private var tab: Tab = .picture

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)
            Divider()
            ScrollView {
                Group {
                    switch tab {
                    case .picture: PictureInspector()
                    case .audio: AudioInspector()
                    case .titles: TitlesInspector()
                    case .looks: LooksInspector()
                    }
                }
                .padding(12)
            }
        }
    }
}

// MARK: - Picture

struct PictureInspector: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        let g = $model.project.grade
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    Task { await model.autoLight() }
                } label: { Label("Auto Light", systemImage: "wand.and.rays") }
                .help("Sets exposure from the current frame (centre-weighted, where the speaker usually stands)")
                Spacer()
                Button("Reset All") { model.resetGrade() }
            }

            Panel(title: "Light", systemImage: "sun.max") {
                AdjustSlider(title: "Exposure", value: g.exposure, range: -2...2,
                             format: { String(format: "%+.1f stops", $0) },
                             help: "Overall brightness, like opening the camera iris. Start here.")
                AdjustSlider(title: "Brightness (midtones)", value: g.brightness, range: -1...1,
                             help: "Brightens faces without washing out blacks or clipping whites")
                AdjustSlider(title: "Contrast", value: g.contrast, range: -1...1)
                AdjustSlider(title: "Highlights", value: g.highlights, range: 0...1,
                             format: { String(format: "%.0f", -$0 * 100) },
                             help: "Brings back detail in bright areas such as stage lights or a white shirt")
                AdjustSlider(title: "Shadows", value: g.shadows, range: -1...1,
                             help: "Lifts or deepens dark areas")
                AdjustSlider(title: "Black level", value: g.blacks, range: -1...1,
                             help: "Positive makes blacks deeper; negative lifts them for a softer look")
            }

            Panel(title: "Color", systemImage: "paintpalette") {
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

            Panel(title: "Color Wheels", systemImage: "circle.hexagongrid") {
                HStack(alignment: .top, spacing: 10) {
                    ColorWheel(title: "Shadows", value: g.lift)
                    ColorWheel(title: "Midtones", value: g.gamma)
                    ColorWheel(title: "Highlights", value: g.gain)
                }
                HelpText("Drag a wheel toward a colour to tint that range. The slider under each wheel brightens or darkens it.")
            }

            Panel(title: "Detail", systemImage: "camera.filters") {
                AdjustSlider(title: "Noise reduction", value: g.denoise, range: 0...1,
                             format: { String(format: "%.0f", $0 * 100) },
                             help: "Smooths grain that appears when dark footage is brightened")
                AdjustSlider(title: "Sharpen", value: g.sharpen, range: 0...1,
                             format: { String(format: "%.0f", $0 * 100) })
                HelpText("Tip: if you raise exposure a lot, add a little noise reduction. Processing is 16-bit and exports are 10-bit, so brightening won't cause blocky banding by itself.")
            }

            Panel(title: "LUT (optional)", systemImage: "cube") {
                if let path = model.project.grade.lutPath {
                    HStack {
                        Text(URL(fileURLWithPath: path).lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Remove") { model.project.grade.lutPath = nil }
                    }
                    AdjustSlider(title: "Intensity", value: g.lutIntensity, range: 0...1, defaultValue: 1,
                                 format: { String(format: "%.0f%%", $0 * 100) })
                } else {
                    Button("Load .cube LUT…") { chooseLUT() }
                    HelpText("A LUT is a ready-made colour look. Optional — the controls above are usually all you need.")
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
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { model.addTitle(style: .lowerThird) } label: { Label("Lower Third", systemImage: "rectangle.bottomthird.inset.filled") }
                Button { model.addTitle(style: .centered) } label: { Label("Centered", systemImage: "textformat") }
            }
            HelpText("Titles are added at the playhead. Use them for the sermon title, speaker name or a scripture reference.")

            ForEach($model.project.titles) { $t in
                Panel(title: t.title.isEmpty ? "Untitled" : t.title, systemImage: "captions.bubble") {
                    TextField("Title", text: $t.title)
                    TextField("Second line (optional)", text: $t.subtitle)
                    Picker("Style", selection: $t.style) {
                        ForEach(TitleStyle.allCases) { Text($0.label).tag($0) }
                    }
                    HStack {
                        Text("Starts \(EditMath.formatTime(t.start))").monospacedDigit()
                        Spacer()
                        Button("Set to playhead") { t.start = model.currentTime }
                        Button("Go") { model.seek(to: t.start + 0.6) }
                    }
                    .font(.callout)
                    AdjustSlider(title: "Duration", value: $t.duration, range: 2...30, defaultValue: 8,
                                 format: { String(format: "%.0f s", $0) })
                    Button(role: .destructive) { model.removeTitle(t.id) } label: { Label("Delete", systemImage: "trash") }
                        .buttonStyle(.link)
                }
            }
        }
    }
}

// MARK: - Looks (presets)

struct LooksInspector: View {
    @EnvironmentObject var model: EditorModel
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Panel(title: "Save this look & sound", systemImage: "square.and.arrow.down") {
                TextField("Name, e.g. “Sunday Main Camera”", text: $newName)
                HStack {
                    Button("Save") {
                        let n = newName.trimmingCharacters(in: .whitespaces)
                        guard !n.isEmpty else { return }
                        model.savePreset(named: n)
                        newName = ""
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    Spacer()
                    Button("Use for all new sermons") { model.savePreset(named: EditorModel.defaultPresetName) }
                        .help("Every video you open for the first time will start with these picture and audio settings (including plugins)")
                }
                HelpText("Saves picture settings and audio settings, including your Waves plugin settings. Trim, cuts and titles are not included.")
            }

            if model.presetNames.isEmpty {
                HelpText("No saved looks yet.")
            }
            ForEach(model.presetNames, id: \.self) { name in
                HStack {
                    VStack(alignment: .leading) {
                        Text(name).font(.body.bold())
                        if name == EditorModel.defaultPresetName {
                            Text("Applied automatically to new videos").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Menu("Apply") {
                        Button("Picture & Sound") { Task { await model.applyPreset(named: name) } }
                        Button("Picture only") { Task { await model.applyPreset(named: name, sound: false) } }
                        Button("Sound only") { Task { await model.applyPreset(named: name, picture: false) } }
                        Divider()
                        Button("Delete", role: .destructive) { model.deletePreset(named: name) }
                    }
                    .fixedSize()
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}
