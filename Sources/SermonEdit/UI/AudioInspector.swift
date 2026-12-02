import SwiftUI

struct AudioInspector: View {
    @EnvironmentObject var model: EditorModel
    @State private var showPluginPicker = false

    var body: some View {
        let a = $model.project.audio
        VStack(alignment: .leading, spacing: 12) {
            if let status = model.audioStatus {
                HelpText(status)
            }

            Panel(title: "Sound source", systemImage: "cable.connector") {
                Picker("Channels", selection: a.channelMode) {
                    ForEach(ChannelMode.allCases) { Text($0.label).tag($0) }
                }
                HelpText("If the soundboard feed is only in one ear, choose that side so the sermon plays in both speakers.")
            }

            Panel(title: "Clean up", systemImage: "sparkles") {
                Toggle("Rumble filter (low cut)", isOn: a.lowCutEnabled)
                if model.project.audio.lowCutEnabled {
                    AdjustSlider(title: "Cut below", value: a.lowCutFrequency, range: 40...200, defaultValue: 80,
                                 format: { String(format: "%.0f Hz", $0) },
                                 help: "Removes stage rumble, HVAC and handling noise. 80–100 Hz is right for most voices.")
                }
                Toggle("Voice isolation (AI noise removal)", isOn: a.voiceIsolation)
                    .disabled(!BuiltInEffects.isSoundIsolationAvailable)
                if !BuiltInEffects.isSoundIsolationAvailable {
                    HelpText("Voice isolation needs a newer version of macOS.")
                } else if model.project.audio.voiceIsolation {
                    AdjustSlider(title: "Amount", value: a.voiceIsolationAmount, range: 0...1, defaultValue: 0.6,
                                 format: { String(format: "%.0f%%", $0 * 100) },
                                 help: "Removes room echo, fans and crowd noise. Use less for a natural sound.")
                }
                Toggle("Noise gate (quiet the gaps)", isOn: a.gateEnabled)
                if model.project.audio.gateEnabled {
                    AdjustSlider(title: "Gate strength", value: a.gateAmount, range: 0...1, defaultValue: 0.3,
                                 format: { String(format: "%.0f%%", $0 * 100) })
                }
            }

            Panel(title: "Tone", systemImage: "slider.vertical.3") {
                HStack {
                    Text("Start from:")
                    Menu("Preset") {
                        ForEach(AudioPreset.all) { preset in
                            Button(preset.name) { preset.apply(&model.project.audio) }
                        }
                    }
                    .fixedSize()
                }
                AdjustSlider(title: "Warmth (150 Hz)", value: a.warmth, range: -6...6,
                             format: { String(format: "%+.1f dB", $0) }, help: "Body and fullness of the voice")
                AdjustSlider(title: "Mud cut (350 Hz)", value: a.mudCut, range: -8...0,
                             format: { String(format: "%+.1f dB", $0) }, help: "Removes boxy, boomy room sound")
                AdjustSlider(title: "Presence (3.5 kHz)", value: a.presence, range: -4...8,
                             format: { String(format: "%+.1f dB", $0) }, help: "Makes words clearer and easier to understand")
                AdjustSlider(title: "Air (10 kHz)", value: a.air, range: -4...6,
                             format: { String(format: "%+.1f dB", $0) }, help: "Crispness and openness. Too much makes ‘s’ sounds harsh.")
            }

            Panel(title: "Level", systemImage: "waveform.path") {
                Toggle("Leveler (evens out loud and soft parts)", isOn: a.levelerEnabled)
                if model.project.audio.levelerEnabled {
                    AdjustSlider(title: "Amount", value: a.levelerAmount, range: 0...1, defaultValue: 0.5,
                                 format: { String(format: "%.0f%%", $0 * 100) },
                                 help: "Pastors often get quiet then loud. Higher = more even, but less natural.")
                }
                AdjustSlider(title: "Listening volume", value: a.previewGain, range: -12...12,
                             format: { String(format: "%+.1f dB", $0) },
                             help: "Only affects what you hear while editing (unless loudness is set to Off when exporting)")
                HelpText("When you export, the volume is set automatically to the YouTube standard (-14 LUFS) with a limiter so it never distorts.")
            }

            Panel(title: "Plugins (Waves & other Audio Units)", systemImage: "puzzlepiece.extension") {
                if model.project.audio.plugins.isEmpty {
                    HelpText("Add Waves plugins (e.g. Renaissance DeEsser, CLA Vocals, NS1, L2) after the built-in tools. Pick the “Stereo” version of each plugin.")
                }
                ForEach(Array(model.project.audio.plugins.enumerated()), id: \.element.id) { index, slot in
                    PluginRow(slot: slot, index: index, count: model.project.audio.plugins.count)
                }
                Button { showPluginPicker = true } label: { Label("Add Plugin…", systemImage: "plus") }
                    .disabled(!model.audioReady && model.info?.audioTrack != nil)
            }
        }
        .sheet(isPresented: $showPluginPicker) { PluginPicker() }
    }
}

struct PluginRow: View {
    @EnvironmentObject var model: EditorModel
    let slot: PluginSlot
    let index: Int
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Toggle("", isOn: Binding(
                get: { !slot.bypassed },
                set: { on in
                    if let i = model.project.audio.plugins.firstIndex(where: { $0.id == slot.id }) {
                        model.project.audio.plugins[i].bypassed = !on
                    }
                }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .help("On / bypass")
            VStack(alignment: .leading, spacing: 0) {
                Text(slot.name).lineLimit(1)
                Text(model.isPluginLoaded(slot.id) ? slot.manufacturer : "Not available — skipped")
                    .font(.caption)
                    .foregroundStyle(model.isPluginLoaded(slot.id) ? Color.secondary : Color.red)
            }
            Spacer()
            Button("Edit") { model.showPluginUI(slot.id) }
                .disabled(!model.isPluginLoaded(slot.id))
            Button { model.movePlugin(slot.id, by: -1) } label: { Image(systemName: "arrow.up") }
                .buttonStyle(.borderless).disabled(index == 0)
            Button { model.movePlugin(slot.id, by: 1) } label: { Image(systemName: "arrow.down") }
                .buttonStyle(.borderless).disabled(index == count - 1)
            Button { model.removePlugin(slot.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
        }
        .padding(6)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct PluginPicker: View {
    @EnvironmentObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selection: AvailablePlugin.ID?
    @State private var adding = false

    private var filtered: [AvailablePlugin] {
        let q = search.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return model.availablePlugins }
        return model.availablePlugins.filter { $0.name.lowercased().contains(q) || $0.manufacturerName.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add an Audio Unit plugin").font(.title3.bold())
            TextField("Search (e.g. “Waves”, “DeEsser”, “L2”)", text: $search)
                .textFieldStyle(.roundedBorder)
            List(filtered, selection: $selection) { p in
                HStack {
                    Text(p.name)
                    Spacer()
                    Text(p.manufacturerName).foregroundStyle(.secondary)
                }
                .tag(p.id)
            }
            .frame(minHeight: 320)
            if model.availablePlugins.isEmpty {
                HelpText("No plugins found. Install Waves plugins with Waves Central (make sure the AU format is installed), then reopen this window.")
            }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                if adding { ProgressView().controlSize(.small) }
                Button("Add") {
                    guard let id = selection, let p = model.availablePlugins.first(where: { $0.id == id }) else { return }
                    adding = true
                    Task {
                        await model.addPlugin(p)
                        adding = false
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil || adding)
            }
        }
        .padding(18)
        .frame(width: 520, height: 500)
        .onAppear { model.refreshAvailablePlugins() }
    }
}
