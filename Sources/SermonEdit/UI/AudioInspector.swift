import SwiftUI

struct AudioInspector: View {
    @EnvironmentObject var model: EditorModel
    @State var showPluginPicker = false

    private var audio: AudioSettings { model.project.audio }

    var body: some View {
        let a = $model.project.audio
        let toneChanged = audio.warmth != 0 || audio.mudCut != 0 || audio.presence != 0 || audio.air != 0

        VStack(alignment: .leading, spacing: 0) {
            // Output meter
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("OUTPUT")
                        .font(Theme.sectionTitle)
                        .tracking(0.9)
                        .foregroundStyle(Theme.textDim)
                    Text(model.audioStatus ?? (model.isPlaying ? "Playing through your settings" : "Press Space to listen"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textFaint)
                        .lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    LevelMeterView(meter: model.audio.meter, thickness: 6)
                        .frame(width: 150)
                    HStack {
                        ForEach(["-60", "-30", "-12", "0"], id: \.self) { l in
                            Text(l)
                            if l != "0" { Spacer() }
                        }
                    }
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(Theme.textFaint)
                    .frame(width: 150)
                }
            }
            .padding(14)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }

            InspectorSection("Source", icon: "cable.connector", isOn: $model.project.sections.source, isModified: audio.channelMode != .stereo, onReset: {
                model.project.audio.channelMode = .stereo
            }) {
                PickerRow(title: "Channels", selection: a.channelMode, items: ChannelMode.allCases,
                          tag: { $0 }, label: { $0.label })
                HelpText("If the soundboard feed is only in one ear, choose that side so the sermon plays in both speakers.")
            }

            InspectorSection("Clean Up", icon: "sparkles", isOn: $model.project.sections.cleanup,
                             isModified: audio.noiseReduction > 0 || audio.deReverb > 0 || audio.voiceIsolationAmount > 0
                                 || audio.gateEnabled || !audio.lowCutEnabled,
                             onReset: {
                                 model.project.audio.noiseReduction = 0
                                 model.project.audio.deReverb = 0
                                 model.project.audio.voiceIsolationAmount = 0
                                 model.project.audio.gateEnabled = false
                                 model.project.audio.lowCutEnabled = true
                                 model.project.audio.lowCutFrequency = 80
                             }) {
                SwitchRow(title: "Rumble Filter (Low Cut)", isOn: a.lowCutEnabled,
                          help: "Removes stage rumble, HVAC and handling noise")
                if audio.lowCutEnabled {
                    AdjustSlider(title: "Cut Below", value: a.lowCutFrequency, range: 40...200, defaultValue: 80,
                                 format: { String(format: "%.0f Hz", $0) },
                                 help: "80–100 Hz is right for most voices")
                }

                LessMoreSlider(title: "Noise Reduction", value: a.noiseReduction,
                               help: "Turns down steady background noise (air conditioning, hiss, hum, fans) under and between the words. It finds the noise by itself.")
                LessMoreSlider(title: "De-Reverb", value: a.deReverb,
                               help: "Turns down the room echo that lingers after each word, so the voice sounds closer and clearer.")
                HelpText("Try Noise Reduction around 40% and De-Reverb around 30%, then listen. Too much makes the voice thin. Noise Reduction needs a second or two of audio to learn the room.")

                if BuiltInEffects.isSoundIsolationAvailable {
                    LessMoreSlider(title: "AI Voice Isolation", value: a.voiceIsolationAmount,
                                   help: "Apple's machine-learning voice isolation, for music, crowd or other voices behind the sermon. Strongest, but can sound processed: try Noise Reduction first.")
                }

                SwitchRow(title: "Noise Gate", isOn: a.gateEnabled, help: "Quiets the background between phrases")
                if audio.gateEnabled {
                    AdjustSlider(title: "Strength", value: a.gateAmount, range: 0...1, defaultValue: 0.3,
                                 format: { String(format: "%.0f%%", $0 * 100) })
                }
            }

            InspectorSection("Tone", icon: "slider.vertical.3", isOn: $model.project.sections.tone, isModified: toneChanged, onReset: {
                AudioPreset.all[0].apply(&model.project.audio)
            }) {
                HStack {
                    Text("Preset")
                        .font(Theme.label)
                        .foregroundStyle(Theme.text.opacity(0.85))
                    Spacer()
                    Menu {
                        ForEach(AudioPreset.all) { preset in
                            Button(preset.name) { preset.apply(&model.project.audio) }
                        }
                    } label: {
                        Text("Choose…")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .foregroundStyle(Theme.accent)
                }
                EQCurveView(settings: audio)
                    .frame(height: 64)
                AdjustSlider(title: "Warmth · 150 Hz", value: a.warmth, range: -6...6,
                             format: { String(format: "%+.1f dB", $0) }, help: "Body and fullness of the voice")
                AdjustSlider(title: "Mud Cut · 350 Hz", value: a.mudCut, range: -8...0,
                             format: { String(format: "%+.1f dB", $0) }, help: "Removes boxy, boomy room sound")
                AdjustSlider(title: "Presence · 3.5 kHz", value: a.presence, range: -4...8,
                             format: { String(format: "%+.1f dB", $0) }, help: "Makes words clearer and easier to understand")
                AdjustSlider(title: "Air · 10 kHz", value: a.air, range: -4...6,
                             format: { String(format: "%+.1f dB", $0) }, help: "Crispness. Too much makes ‘s’ sounds harsh.")
            }

            InspectorSection("Dynamics", icon: "waveform.path", isOn: $model.project.sections.dynamics,
                             isModified: !audio.levelerEnabled || audio.levelerAmount != 0.5 || !audio.limiterEnabled
                                 || audio.limiterGain != 0 || audio.limiterCeiling != -1,
                             onReset: {
                                 model.project.audio.levelerEnabled = true
                                 model.project.audio.levelerAmount = 0.5
                                 model.project.audio.limiterEnabled = true
                                 model.project.audio.limiterGain = 0
                                 model.project.audio.limiterCeiling = -1
                             }) {
                SwitchRow(title: "Leveler", isOn: a.levelerEnabled, help: "Evens out loud and soft passages")
                if audio.levelerEnabled {
                    AdjustSlider(title: "Amount", value: a.levelerAmount, range: 0...1, defaultValue: 0.5,
                                 format: { String(format: "%.0f%%", $0 * 100) },
                                 help: "Higher = more even, but less natural")
                }

                SubHeader(title: "Limiter", detail: "Final output · last in the chain")
                SwitchRow(title: "Limiter", isOn: a.limiterEnabled,
                          help: "Sets the final level and stops any peak going over the ceiling. It runs after the plugins.")
                AdjustSlider(title: "Output Gain", value: a.limiterGain, range: -12...18, defaultValue: 0,
                             format: { String(format: "%+.1f dB", $0) },
                             help: "Raises or lowers the whole sermon. Use the guide below to set it.")
                if audio.limiterEnabled {
                    AdjustSlider(title: "Ceiling", value: a.limiterCeiling, range: -3...(-0.5), defaultValue: -1,
                                 format: { String(format: "%.1f dBTP", $0) },
                                 help: "The highest any peak may reach. −1 dB is the YouTube and podcast standard.")
                }
                LoudnessGuide()

                AdjustSlider(title: "Listening Volume", value: a.previewGain, range: -12...12,
                             format: { String(format: "%+.1f dB", $0) },
                             help: "Only changes how loud it plays on your speakers while editing. It does not change the export or the meters.")
            }

            InspectorSection("Plugins", icon: "puzzlepiece.extension", isOn: $model.project.sections.plugins, isModified: !audio.plugins.isEmpty) {
                if audio.plugins.isEmpty {
                    HelpText("Add Waves or other Audio Unit plugins after the built-in tools. Choose the “Stereo” version of each plugin.")
                }
                VStack(spacing: 6) {
                    ForEach(Array(audio.plugins.enumerated()), id: \.element.id) { index, slot in
                        PluginRow(slot: slot, index: index, count: audio.plugins.count)
                    }
                }
                ToolButton("Add Plugin…", icon: "plus") { showPluginPicker = true }
                    .disabled(!model.audioReady && model.info?.audioTrack != nil)
            }
        }
        .sheet(isPresented: $showPluginPicker) { PluginPicker() }
    }
}

/// 0…1 slider shown as Off / percent with "Less" and "More" captions.
struct LessMoreSlider: View {
    let title: String
    @Binding var value: Double
    var help: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            AdjustSlider(title: title, value: $value, range: 0...1, defaultValue: 0,
                         format: { $0 < 0.005 ? "Off" : String(format: "%.0f%%", $0 * 100) },
                         help: help)
            HStack {
                Text("Less")
                Spacer()
                Text("More")
            }
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(Theme.textFaint)
        }
    }
}

/// Small visual of the tone EQ (approximate, for orientation).
struct EQCurveView: View {
    let settings: AudioSettings

    var body: some View {
        Canvas { ctx, size in
            // Grid
            for db in [-6.0, 0, 6] {
                let y = yFor(db, size)
                var p = Path(); p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(db == 0 ? Theme.hairlineStrong : Theme.hairline), lineWidth: 1)
            }
            for f in [100.0, 1000, 10000] {
                let x = xFor(f, size)
                var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(p, with: .color(Theme.hairline), lineWidth: 1)
            }
            // Curve
            var curve = Path()
            let n = 120
            for i in 0...n {
                let f = 20 * pow(1000, Double(i) / Double(n))      // 20 Hz … 20 kHz
                let pt = CGPoint(x: xFor(f, size), y: yFor(response(f), size))
                if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
            }
            var fill = curve
            fill.addLine(to: CGPoint(x: size.width, y: yFor(0, size)))
            fill.addLine(to: CGPoint(x: 0, y: yFor(0, size)))
            fill.closeSubpath()
            ctx.fill(fill, with: .color(Theme.accent.opacity(0.12)))
            ctx.stroke(curve, with: .color(Theme.accent), lineWidth: 1.5)
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func xFor(_ f: Double, _ size: CGSize) -> CGFloat {
        CGFloat(log10(f / 20) / 3) * size.width
    }

    private func yFor(_ db: Double, _ size: CGSize) -> CGFloat {
        size.height / 2 - CGFloat(db / 12) * (size.height / 2 - 4)
    }

    /// Rough magnitude response (dB) of the tone controls, for display only.
    private func response(_ f: Double) -> Double {
        func bell(_ f0: Double, _ gain: Double, _ octaves: Double) -> Double {
            let d = log2(f / f0) / (octaves / 2)
            return gain * exp(-d * d)
        }
        func shelf(_ f0: Double, _ gain: Double, high: Bool) -> Double {
            let d = log2(f / f0) * 2.5
            let s = 1 / (1 + exp(high ? -d : d))
            return gain * s
        }
        var db = shelf(150, settings.warmth, high: false)
            + bell(350, settings.mudCut, 1.2)
            + bell(3500, settings.presence, 1.5)
            + shelf(10_000, settings.air, high: true)
        if settings.lowCutEnabled && f < settings.lowCutFrequency * 2 {
            db -= 12 * max(0, log2(settings.lowCutFrequency / f) + 0.25)
        }
        return max(-12, min(12, db))
    }
}

struct PluginRow: View {
    @EnvironmentObject var model: EditorModel
    let slot: PluginSlot
    let index: Int
    let count: Int
    @State var hovering = false

    var body: some View {
        let loaded = model.isPluginLoaded(slot.id)
        HStack(spacing: 10) {
            Text("\(index + 1)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.textFaint)
                .frame(width: 12)
            Button {
                if let i = model.project.audio.plugins.firstIndex(where: { $0.id == slot.id }) {
                    model.project.audio.plugins[i].bypassed.toggle()
                }
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(slot.bypassed || !loaded ? Theme.textFaint : Theme.accent)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(slot.bypassed ? Theme.well : Theme.accent.opacity(0.15)))
            }
            .buttonStyle(.plain)
            .help(slot.bypassed ? "Turn on" : "Bypass")

            VStack(alignment: .leading, spacing: 1) {
                Text(slot.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(slot.bypassed ? Theme.textDim : Theme.text)
                    .lineLimit(1)
                Text(loaded ? slot.manufacturer : "Not available — skipped")
                    .font(.system(size: 10))
                    .foregroundStyle(loaded ? Theme.textFaint : Theme.danger)
            }
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                IconButton(icon: "chevron.up", size: 10, help: "Move earlier") { model.movePlugin(slot.id, by: -1) }
                    .disabled(index == 0)
                IconButton(icon: "chevron.down", size: 10, help: "Move later") { model.movePlugin(slot.id, by: 1) }
                    .disabled(index == count - 1)
                IconButton(icon: "trash", size: 10, help: "Remove") { model.removePlugin(slot.id) }
            }
            .opacity(hovering ? 1 : 0)
            ToolButton("Edit", icon: "slider.horizontal.3") { model.showPluginUI(slot.id) }
                .disabled(!loaded)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(hovering ? Theme.raisedHover : Theme.raised.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline, lineWidth: 1))
        .onHover { hovering = $0 }
    }
}

struct PluginPicker: View {
    @EnvironmentObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State var search = ""
    @State var selection: AvailablePlugin.ID?
    @State var adding = false

    private var filtered: [AvailablePlugin] {
        let q = search.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return model.availablePlugins }
        return model.availablePlugins.filter { $0.name.lowercased().contains(q) || $0.manufacturerName.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "puzzlepiece.extension.fill").foregroundStyle(Theme.accent)
                Text("Add Plugin").font(Theme.heading(21)).foregroundStyle(Theme.text)
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.textFaint)
                TextField("Search, e.g. “Waves”, “DeEsser”, “CLA”", text: $search)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 7).fill(Theme.well))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.hairline, lineWidth: 1))

            List(filtered, selection: $selection) { p in
                HStack {
                    Text(p.name).foregroundStyle(Theme.text)
                    Spacer()
                    Text(p.manufacturerName).font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                }
                .tag(p.id)
            }
            .scrollContentBackground(.hidden)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.well))
            .frame(minHeight: 320)

            if model.availablePlugins.isEmpty {
                HelpText("No plugins found. Install Waves plugins with Waves Central (make sure the AU format is installed), then reopen this window.")
            }
            HStack {
                Button("Cancel") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if adding { ProgressView().controlSize(.small) }
                Button("Add Plugin") {
                    guard let id = selection, let p = model.availablePlugins.first(where: { $0.id == id }) else { return }
                    adding = true
                    Task {
                        await model.addPlugin(p)
                        adding = false
                        dismiss()
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil || adding)
            }
        }
        .padding(20)
        .frame(width: 540, height: 520)
        .background(Theme.panel)
        .onAppear { model.refreshAvailablePlugins() }
    }
}
