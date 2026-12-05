import AppKit
import CoreImage
import SwiftUI

/// Step-by-step colour correction. The first time, it creates a profile of how
/// the speaker should look; every week after, it matches the new recording to
/// that profile so skin tones and brightness come out the same.
struct ColorMatchWizard: View {
    @EnvironmentObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    enum Step: Int, CaseIterable {
        case profile, frame, face, adjust, save

        var title: String {
            switch self {
            case .profile: return "Profile"
            case .frame: return "Frame"
            case .face: return "Face"
            case .adjust: return "Fine-tune"
            case .save: return "Finish"
            }
        }
    }

    @State var step: Step = .profile
    @State var profileID: UUID?          // nil = create a new profile
    @State var frameTime: Double = 0
    @State var still: CIImage?
    @State var stillTime: Double = -1
    @State var preview: CGImage?
    @State var scopes: ScopeResult?
    @State var facePoint: CGPoint?
    @State var message: String?
    @State var originalGrade = VideoGrade()
    @State var started = false
    @State var profileName = ""
    @State var updateProfile = false
    @State var showBefore = false

    private var profile: ColorMatchProfile? { model.colorProfiles.first { $0.id == profileID } }

    private struct PreviewKey: Equatable {
        var time: Double
        var grade: VideoGrade
        var before: Bool
        var face: CGPoint?
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            HStack(spacing: 0) {
                previewArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { sidebar }
                        .padding(18)
                }
                .frame(width: 320)
                .background(Theme.panel)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.hairline).frame(width: 1) }
            }
            footer
        }
        .frame(width: 1040, height: 700)
        .background(Theme.window)
        .onAppear(perform: start)
        .onChange(of: frameTime) { _, _ in facePoint = nil; message = nil }
        .task(id: PreviewKey(time: frameTime, grade: model.project.grade, before: showBefore, face: facePoint)) {
            await refreshPreview()
        }
    }

    // MARK: Header / footer

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "person.crop.rectangle.badge.plus")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent.opacity(0.14)))
            VStack(alignment: .leading, spacing: 1) {
                Text("Color Match").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                Text(profile.map { "Matching to “\($0.name)”" } ?? "First-time setup — creating a profile")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
            Spacer()
            HStack(spacing: 4) {
                ForEach(Step.allCases, id: \.self) { s in
                    let done = s.rawValue < step.rawValue
                    HStack(spacing: 5) {
                        ZStack {
                            Circle().fill(s == step ? Theme.accent : (done ? Theme.accent.opacity(0.25) : Theme.well))
                            if done {
                                Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.accent)
                            } else {
                                Text("\(s.rawValue + 1)").font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(s == step ? Color.black.opacity(0.85) : Theme.textFaint)
                            }
                        }
                        .frame(width: 18, height: 18)
                        Text(s.title)
                            .font(.system(size: 11, weight: s == step ? .semibold : .regular))
                            .foregroundStyle(s == step ? Theme.text : Theme.textFaint)
                    }
                    if s != .save {
                        Rectangle().fill(Theme.hairlineStrong).frame(width: 14, height: 1)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Cancel") { cancel() }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
            Spacer()
            if step != .profile {
                Button("Back") { go(-1) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            if step == .save {
                Button(finishTitle) { finish() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Continue") { go(1) }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canContinue)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private var canContinue: Bool {
        switch step {
        case .profile: return true
        case .frame: return still != nil
        case .face: return facePoint != nil && message == nil
        case .adjust, .save: return true
        }
    }

    private var finishTitle: String {
        if profile == nil { return profileName.trimmingCharacters(in: .whitespaces).isEmpty ? "Finish Without Saving" : "Save Profile & Finish" }
        return updateProfile ? "Update Profile & Finish" : "Finish"
    }

    // MARK: Preview

    private var previewArea: some View {
        GeometryReader { geo in
            let rect = fitRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                Theme.window
                if let preview {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: rect.width, height: rect.height)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.hairline, lineWidth: 1))
                        .position(x: rect.midX, y: rect.midY)
                } else {
                    ProgressView().controlSize(.small).position(x: geo.size.width / 2, y: geo.size.height / 2)
                }

                if step == .face {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active: NSCursor.crosshair.set()
                            case .ended: NSCursor.arrow.set()
                            }
                        }
                        .onTapGesture(coordinateSpace: .local) { loc in
                            guard rect.contains(loc) else { return }
                            pickFace(CGPoint(x: (loc.x - rect.minX) / rect.width, y: (loc.y - rect.minY) / rect.height))
                        }
                }

                if let f = facePoint, step.rawValue >= Step.face.rawValue {
                    let side = max(10, rect.height * 0.022)
                    ZStack {
                        Circle().stroke(Theme.accent, lineWidth: 2).frame(width: side + 18, height: side + 18)
                        RoundedRectangle(cornerRadius: 1.5).stroke(Color.white, lineWidth: 1.5).frame(width: side, height: side)
                    }
                    .shadow(color: .black.opacity(0.7), radius: 2)
                    .position(x: rect.minX + f.x * rect.width, y: rect.minY + f.y * rect.height)
                    .allowsHitTesting(false)
                }

                if step == .adjust || step == .save {
                    HStack {
                        Spacer()
                        Text(showBefore ? "BEFORE" : "AFTER")
                            .font(.system(size: 10, weight: .bold)).tracking(0.8)
                            .foregroundStyle(showBefore ? Color.black.opacity(0.85) : Theme.text)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(showBefore ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.ultraThinMaterial)))
                            .onLongPressGesture(minimumDuration: 0, pressing: { showBefore = $0 }, perform: {})
                            .help("Hold to see the picture before Color Match")
                    }
                    .padding(.top, rect.minY + 10)
                    .padding(.trailing, geo.size.width - rect.maxX + 10)
                }
            }
        }
        .padding(16)
    }

    private func fitRect(in size: CGSize) -> CGRect {
        let n = preview.map { CGSize(width: $0.width, height: $0.height) } ?? model.info?.naturalSize ?? CGSize(width: 16, height: 9)
        guard n.width > 0, n.height > 0, size.width > 0, size.height > 0 else { return .zero }
        let s = min(size.width / n.width, size.height / n.height)
        let w = n.width * s, h = n.height * s
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    // MARK: Sidebar per step

    @ViewBuilder
    private var sidebar: some View {
        switch step {
        case .profile: profileStep
        case .frame: frameStep
        case .face: faceStep
        case .adjust: adjustStep
        case .save: saveStep
        }
    }

    private func stepTitle(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
        }
    }

    private var profileStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepTitle("Who are you matching?",
                      "A profile remembers exactly how a speaker's skin and brightness should look. Create one the first week, then pick it every week after so every sermon matches.")
            VStack(spacing: 6) {
                ForEach(model.colorProfiles) { p in
                    ProfileRow(name: p.name,
                               detail: "Face \(Int((p.faceLuma * 100).rounded())) IRE · saved \(p.created.formatted(date: .abbreviated, time: .omitted))",
                               swatch: swatch(luma: p.faceLuma, cb: p.faceCb ?? 0, cr: p.faceCr ?? 0),
                               selected: profileID == p.id,
                               onDelete: { model.deleteColorProfile(p); if profileID == p.id { profileID = nil } }) {
                        profileID = p.id
                    }
                }
                ProfileRow(name: "New profile", detail: "First time with this speaker or room",
                           swatch: nil, selected: profileID == nil, onDelete: nil) {
                    profileID = nil
                }
            }
            HelpText("Make a separate profile for each regular speaker, or for different rooms or cameras.")
        }
    }

    private var frameStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepTitle("Choose a good frame",
                      "Find a moment where the speaker faces the camera, in their usual light, not walking through a spotlight or shadow.")
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Position").font(Theme.label).foregroundStyle(Theme.textDim)
                    Spacer()
                    Text(EditMath.timecode(frameTime, fps: model.frameRate))
                        .font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(Theme.text)
                }
                Slider(value: $frameTime, in: 0...max(model.duration, 0.1))
                    .tint(Theme.accent)
                    .controlSize(.small)
                HStack(spacing: 6) {
                    ToolButton("10s", icon: "gobackward.10") { nudge(-10) }
                    ToolButton("1s", icon: "chevron.left") { nudge(-1) }
                    ToolButton("1s", icon: "chevron.right") { nudge(1) }
                    ToolButton("10s", icon: "goforward.10") { nudge(10) }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.raised.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.hairline, lineWidth: 1))
            checklist([
                "Face clearly visible and lit",
                "Not overexposed (no pure-white forehead)",
                "Typical moment of the sermon",
            ])
        }
    }

    private var faceStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepTitle("Click the face",
                      "Click the speaker's forehead or cheek, away from shine, shadow, hair and glasses. You can click again to try another spot.")
            if let message {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger)
                    Text(message).font(.system(size: 11.5)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.danger.opacity(0.1)))
            } else if facePoint != nil {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.trim)
                    Text(profile == nil ? "Balanced to natural skin." : "Matched to “\(profile!.name)”.")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                }
                FaceReadout(face: scopes?.face, targetLuma: profile?.faceLuma)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "hand.point.up.left.fill").foregroundStyle(Theme.accent)
                    Text("Waiting for a click on the picture…").font(.system(size: 12)).foregroundStyle(Theme.textDim)
                }
            }
            VectorscopeView(image: scopes?.vectorscope, face: scopes?.face, target: profileTarget)
                .frame(height: 210)
        }
    }

    private var adjustStep: some View {
        let g = $model.project.grade
        return VStack(alignment: .leading, spacing: 14) {
            stepTitle("Check and fine-tune",
                      profile == nil
                        ? "Adjust to taste. Aim for the white dot on the dashed skin line and a face around 55–70 on the waveform (lower for darker skin is normal)."
                        : "This should already match. Small tweaks here apply to this video only unless you update the profile next.")
            FaceReadout(face: scopes?.face, targetLuma: profile?.faceLuma)
            VectorscopeView(image: scopes?.vectorscope, face: scopes?.face, target: profileTarget)
                .frame(height: 190)
            WaveformView(image: scopes?.waveform, faceLuma: scopes?.face?.luma, targetLuma: profile?.faceLuma)
                .frame(height: 110)
            VStack(spacing: 10) {
                AdjustSlider(title: "Exposure", value: g.exposure, range: -2...2,
                             format: { String(format: "%+.2f EV", $0) })
                AdjustSlider(title: "Temperature", value: g.temperature, range: -100...100,
                             format: { String(format: "%+.0f", $0) }, help: "Warmer / cooler")
                AdjustSlider(title: "Tint", value: g.tint, range: -100...100,
                             format: { String(format: "%+.0f", $0) }, help: "Green / magenta")
                AdjustSlider(title: "Saturation", value: g.saturation, range: 0...2, defaultValue: 1,
                             format: { String(format: "%.0f%%", $0 * 100) })
                AdjustSlider(title: "Contrast", value: g.contrast, range: -1...1)
            }
        }
    }

    private var saveStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let profile {
                stepTitle("All set",
                          "This recording now matches “\(profile.name)”. Next week: open the new sermon, run Color Match, choose this profile and click the face.")
                VStack(alignment: .leading, spacing: 6) {
                    SwitchRow(title: "Update profile with today's tweaks", isOn: $updateProfile)
                    HelpText("Turn on only if today's result looks better than the saved one; future weeks will match this video instead.")
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.raised.opacity(0.55)))
            } else {
                stepTitle("Save this as a profile",
                          "Name it after the speaker (and room, if you record in more than one). Every week after, choose it and click the face — the colour and brightness will match this video.")
                ProTextField(placeholder: "e.g. Pastor James – Main Stage", text: $profileName, prominent: true)
                HelpText("The profile also keeps today's contrast, saturation, colour wheels and LUT, so the whole look carries over.")
            }
            FaceReadout(face: scopes?.face, targetLuma: profile?.faceLuma)
            checklist(["White balance from skin", "Face brightness set", "Look applied to the whole video"])
        }
    }

    private var profileTarget: (cb: Double, cr: Double)? {
        guard let p = profile, let cb = p.faceCb, let cr = p.faceCr else { return nil }
        return (cb, cr)
    }

    private func checklist(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { item in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                    Text(item).font(.system(size: 11.5)).foregroundStyle(Theme.textDim)
                }
            }
        }
    }

    private func swatch(luma: Double, cb: Double, cr: Double) -> Color {
        let r = luma + 1.5748 * cr, b = luma + 1.8556 * cb
        let g = (luma - 0.2126 * r - 0.0722 * b) / 0.7152
        return Color(red: min(max(r, 0), 1), green: min(max(g, 0), 1), blue: min(max(b, 0), 1))
    }

    // MARK: Actions

    private func start() {
        guard !started else { return }
        started = true
        model.pause()
        model.compareOriginal = false
        model.cancelColorPick()
        originalGrade = model.project.grade
        frameTime = model.currentTime
        profileID = model.lastColorProfile?.id ?? model.colorProfiles.first?.id
    }

    private func go(_ delta: Int) {
        guard let next = Step(rawValue: step.rawValue + delta) else { return }
        if step == .frame && delta > 0 { model.seek(to: frameTime) }
        if step == .profile && delta > 0, let p = profile, profileName.isEmpty { profileName = p.name }
        withAnimation(.easeOut(duration: 0.15)) { step = next }
    }

    private func nudge(_ seconds: Double) {
        frameTime = min(max(frameTime + seconds, 0), max(model.duration - 0.05, 0))
    }

    private func pickFace(_ point: CGPoint) {
        guard let still else { return }
        NSCursor.arrow.set()
        facePoint = point
        message = model.colorMatch(still: still, face: point, profile: profile)
    }

    private func refreshPreview() async {
        try? await Task.sleep(for: .milliseconds(40))
        guard !Task.isCancelled else { return }
        if still == nil || stillTime != frameTime {
            let t = frameTime
            guard let img = try? await model.sourceStill(at: t), !Task.isCancelled else { return }
            still = img
            stillTime = t
        }
        guard let still else { return }
        let img = showBefore ? still : model.renderer.gradedStill(still, respectBypass: false)
        let bm = model.renderBitmap(img, width: 1280)
        preview = ScopeAnalyzer.makeImage(bm.bytes, bm.width, bm.height, space: FrameRenderer.rec709)
        let patch = facePoint.map { p -> CGRect in
            let side = max(3, Double(bm.height) * 0.022)
            return CGRect(x: p.x * Double(bm.width) - side / 2, y: p.y * Double(bm.height) - side / 2, width: side, height: side)
        }
        let result = await Task.detached(priority: .userInitiated) {
            ScopeAnalyzer.analyze(rgba: bm.bytes, width: bm.width, height: bm.height, step: 2, facePatch: patch)
        }.value
        if !Task.isCancelled { scopes = result }
    }

    private func cancel() {
        model.project.grade = originalGrade
        dismiss()
    }

    private func finish() {
        if let still, let face = facePoint {
            let name = profileName.trimmingCharacters(in: .whitespaces)
            if let existing = profile {
                if updateProfile, let p = model.makeColorProfile(name: existing.name, still: still, face: face, updating: existing) {
                    model.saveColorProfile(p)
                } else {
                    model.lastColorProfileID = existing.id
                }
            } else if !name.isEmpty, let p = model.makeColorProfile(name: name, still: still, face: face) {
                model.saveColorProfile(p)
            }
        }
        dismiss()
    }
}

/// Face brightness + hue, in plain words.
struct FaceReadout: View {
    let face: SkinMeasure?
    var targetLuma: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row(icon: "sun.max", title: "Face brightness",
                value: face.map { m -> String in
                    let target = targetLuma.map { "  (target \(Int(($0 * 100).rounded())))" } ?? ""
                    return "\(m.ire)" + target
                } ?? "—",
                detail: face.map { m -> String in
                    if let t = targetLuma {
                        return abs(m.luma - t) < 0.02 ? "Matches the profile" : (m.luma < t ? "Darker than the profile" : "Brighter than the profile")
                    }
                    return m.brightnessDescription
                } ?? "Click a face to measure",
                good: face.map { m -> Bool in
                    if let t = targetLuma { return abs(m.luma - t) < 0.02 }
                    return (0.40...0.75).contains(m.luma)
                })
            row(icon: "paintpalette", title: "Skin hue",
                value: face.map { String(format: "%.0f°", $0.angle) } ?? "—",
                detail: face?.hueDescription ?? "",
                good: face.map { m -> Bool in abs(m.skinLineOffset) < 4 })
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.raised.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.hairline, lineWidth: 1))
    }

    private func row(icon: String, title: String, value: String, detail: String, good: Bool?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Theme.textDim).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.text)
                    Spacer()
                    Text(value).font(.system(size: 11.5, weight: .medium, design: .monospaced)).foregroundStyle(Theme.text)
                }
                HStack(spacing: 5) {
                    if let good {
                        Circle().fill(good ? Theme.trim : Theme.accent).frame(width: 6, height: 6)
                    }
                    Text(detail).font(.system(size: 10.5)).foregroundStyle(Theme.textDim)
                }
            }
        }
    }
}

struct ProfileRow: View {
    let name: String
    let detail: String
    let swatch: Color?
    let selected: Bool
    let onDelete: (() -> Void)?
    let action: () -> Void
    @State var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? Theme.accent : Theme.textFaint)
                if let swatch {
                    Circle().fill(swatch).frame(width: 22, height: 22)
                        .overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 1))
                } else {
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textDim)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Theme.well))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(detail).font(.system(size: 10.5)).foregroundStyle(Theme.textFaint).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let onDelete, hovering {
                    IconButton(icon: "trash", size: 10, help: "Delete profile", action: onDelete)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Theme.accent.opacity(0.1) : (hovering ? Theme.raisedHover : Theme.raised.opacity(0.6))))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Theme.accent.opacity(0.7) : Theme.hairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
