import SwiftUI

/// Small spaced-capital heading inside an inspector section.
struct SubHeader: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title.uppercased())
                    .font(Brand.sans(10.5, weight: .semibold))
                    .tracking(1.3)
                    .foregroundStyle(Theme.textDim)
                if let detail {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textFaint)
                }
            }
        }
        .padding(.top, 4)
    }
}

/// Live guide for setting the final level: shows how loud the sermon is now
/// and on average against the target for YouTube or podcasts, how hard the
/// limiter is working, and says what to change.
struct LoudnessGuide: View {
    @EnvironmentObject var model: EditorModel

    static let minimumSeconds = 15.0
    static let scale: ClosedRange<Double> = -32 ... -6
    private static let amber = Color(red: 0.98, green: 0.80, blue: 0.30)

    var body: some View {
        let target = model.project.audio.loudnessGuide.lufs ?? -14
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Aim for")
                    .font(Theme.label)
                    .foregroundStyle(Theme.text.opacity(0.85))
                Spacer()
                Picker("", selection: $model.project.audio.loudnessGuide) {
                    Text("YouTube −14").tag(LoudnessTarget.web)
                    Text("Podcast −16").tag(LoudnessTarget.podcast)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .fixedSize()
            }

            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let reading = model.audio.loudness.read()
                let reduction = model.audio.readGainReduction()
                VStack(alignment: .leading, spacing: 9) {
                    LoudnessBar(shortTerm: reading.shortTerm, average: reading.integrated, target: target)
                        .frame(height: 30)
                    readouts(reading, reduction: reduction)
                    advice(reading, reduction: reduction, target: target)
                    ToolButton("Set Output Gain for Me", icon: "wand.and.stars") { autoSet(target: target) }
                        .disabled(reading.integrated == nil || reading.seconds < Self.minimumSeconds)
                        .help("Uses the average loudness of what you just played to set the Output Gain. Play at least \(Int(Self.minimumSeconds)) seconds of normal speaking first.")
                }
            }

            HelpText("While the pastor speaks normally, keep the Average in the green band. YouTube and Facebook use −14 LUFS; Apple Podcasts and Spotify −16 LUFS. Peaks never go above the ceiling. Short loud moments can pass the target: the limiter catches them.")
            HelpText("Export checks the level again and fine-tunes it to the target chosen there. Choose “As set in the Limiter” in Export to keep your setting exactly.")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.well))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline, lineWidth: 1))
    }

    private func autoSet(target: Double) {
        guard let measured = model.audio.loudness.read().integrated else { return }
        let gain = model.project.audio.limiterGain + (target - measured)
        model.project.audio.limiterGain = ((gain * 2).rounded() / 2).clamped(to: -12...18)
        model.audio.loudness.reset()
    }

    // MARK: Pieces

    private func readouts(_ r: LiveLoudness.Reading, reduction: Double) -> some View {
        HStack(spacing: 0) {
            readout("NOW", r.shortTerm.map { String(format: "%.1f", $0) } ?? "–", unit: "LUFS")
            Spacer()
            readout("AVERAGE", r.integrated.map { String(format: "%.1f", $0) } ?? "–", unit: "LUFS", highlight: true)
            Spacer()
            readout("LIMITING", reduction < 0.05 ? "0.0" : String(format: "−%.1f", reduction), unit: "dB",
                    warn: reduction > 6)
        }
    }

    private func readout(_ title: String, _ value: String, unit: String, highlight: Bool = false, warn: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Brand.sans(9, weight: .semibold))
                .tracking(1)
                .foregroundStyle(Theme.textFaint)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(warn ? Self.amber : highlight ? Theme.accent : Theme.text)
                Text(unit)
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.textFaint)
            }
        }
    }

    private func advice(_ r: LiveLoudness.Reading, reduction: Double, target: Double) -> some View {
        let name = model.project.audio.loudnessGuide == .podcast ? "podcasts" : "YouTube"
        let (icon, text, color): (String, String, Color) = {
            guard let avg = r.integrated, r.seconds >= Self.minimumSeconds else {
                if !model.isPlaying && r.integrated == nil {
                    return ("play.circle", "Press Space and play a few minutes of normal preaching.", Theme.textDim)
                }
                return ("waveform", "Measuring… keep playing (\(Int(r.seconds)) of \(Int(Self.minimumSeconds)) s).", Theme.textDim)
            }
            let diff = target - avg
            func amount(_ v: Double) -> String { String(format: "%.1f", (abs(v) * 2).rounded() / 2) }
            if diff < -1 {
                return ("arrow.down.circle.fill", "Too loud: lower Output Gain by about \(amount(diff)) dB.", Theme.accent)
            }
            if reduction > 6 {
                return ("exclamationmark.triangle.fill",
                        "The limiter is working hard. Lower Output Gain a little and raise the Leveler instead, so the voice doesn't sound squashed.",
                        Self.amber)
            }
            if diff > 1 {
                return ("arrow.up.circle.fill", "Too quiet: raise Output Gain by about \(amount(diff)) dB.", Theme.accent)
            }
            return ("checkmark.circle.fill", "On target for \(name).", Theme.trim)
        }()
        return HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Theme.text.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Horizontal loudness scale: green target band, a bar for the last 3 seconds
/// and a honey marker for the average.
struct LoudnessBar: View {
    let shortTerm: Double?
    let average: Double?
    let target: Double

    var body: some View {
        Canvas { ctx, size in
            let range = LoudnessGuide.scale
            func x(_ lufs: Double) -> CGFloat {
                CGFloat((lufs.clamped(to: range) - range.lowerBound) / (range.upperBound - range.lowerBound)) * size.width
            }
            let barTop: CGFloat = 7, barHeight: CGFloat = 10
            let track = CGRect(x: 0, y: barTop, width: size.width, height: barHeight)
            ctx.fill(Path(roundedRect: track, cornerRadius: 2.5), with: .color(Theme.raised))

            // Target band: ±1 LU strong, ±2 LU soft.
            let soft = CGRect(x: x(target - 2), y: barTop, width: x(target + 2) - x(target - 2), height: barHeight)
            ctx.fill(Path(soft), with: .color(Theme.trim.opacity(0.16)))
            let strong = CGRect(x: x(target - 1), y: barTop, width: x(target + 1) - x(target - 1), height: barHeight)
            ctx.fill(Path(strong), with: .color(Theme.trim.opacity(0.38)))

            // Last 3 seconds.
            if let s = shortTerm, s > range.lowerBound {
                let colour = abs(s - target) <= 1 ? Theme.trim : s > target + 1 ? Theme.accent : Brand.cream.opacity(0.55)
                let fill = CGRect(x: 0, y: barTop + 3, width: x(s), height: barHeight - 6)
                ctx.fill(Path(roundedRect: fill, cornerRadius: 1.5), with: .color(colour))
            }

            // Average marker (triangle above the bar + line through it).
            if let a = average {
                let ax = x(a)
                var tri = Path()
                tri.move(to: CGPoint(x: ax - 4, y: 0))
                tri.addLine(to: CGPoint(x: ax + 4, y: 0))
                tri.addLine(to: CGPoint(x: ax, y: barTop - 1))
                tri.closeSubpath()
                ctx.fill(tri, with: .color(Theme.accent))
                ctx.fill(Path(CGRect(x: ax - 1, y: barTop, width: 2, height: barHeight)), with: .color(Theme.accent))
            }

            // Scale.
            for v in stride(from: -30.0, through: -6.0, by: 6.0) {
                let tx = x(v)
                ctx.fill(Path(CGRect(x: tx - 0.5, y: barTop + barHeight, width: 1, height: 3)), with: .color(Theme.textFaint))
                ctx.draw(Text(String(format: "%.0f", v)).font(.system(size: 8, design: .monospaced)).foregroundColor(Theme.textFaint),
                         at: CGPoint(x: min(max(tx, 8), size.width - 8), y: size.height - 4))
            }
        }
        .accessibilityLabel("Loudness meter")
    }
}
