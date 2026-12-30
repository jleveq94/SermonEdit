import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The outro card as it looks `time` seconds in. Same math as the export.
struct OutroPicture: View {
    let bumper: OutroBumper
    let time: Double

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let f = bumper.frame(at: time)
            let c = bumper.background.rgb
            ZStack {
                Color.black
                ZStack {
                    Color(.sRGB, red: c.r, green: c.g, blue: c.b)
                    if let img = OutroImageCache.image(bumper.imagePath) {
                        let r = OutroBumper.logoRect(imageSize: img.size, in: size, logoSize: bumper.logoSize)
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: r.width, height: r.height)
                            .scaleEffect(f.scale)
                    } else {
                        Image(systemName: "photo")
                            .font(.system(size: min(size.height * 0.3, 40)))
                            .foregroundStyle(Color.gray)
                    }
                }
                .opacity(f.opacity)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }
}

/// Shows the outro over the picture while the playhead is in it.
struct OutroOverlay: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        GeometryReader { geo in
            if let t = model.outroTime, let b = model.project.outro {
                let r = Self.pictureRect(model.info?.naturalSize, in: geo.size)
                OutroPicture(bumper: b, time: t)
                    .frame(width: r.width, height: r.height)
                    .position(x: r.midX, y: r.midY)
                    .allowsHitTesting(false)
            }
        }
    }

    static func pictureRect(_ natural: CGSize?, in size: CGSize) -> CGRect {
        guard let n = natural, n.width > 0, n.height > 0, size.width > 0, size.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let s = min(size.width / n.width, size.height / n.height)
        let w = n.width * s, h = n.height * s
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }
}

/// Drops on the timeline (or the window): a saved outro, an image (new outro) or a video.
enum OutroDrop {
    static let types: [UTType] = [.fileURL, .utf8PlainText, .plainText]

    @MainActor
    static func handle(_ providers: [NSItemProvider], model: EditorModel) -> Bool {
        for p in providers {
            // Files first: a saved outro is dragged as text, which would also read as a URL.
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier), p.canLoadObject(ofClass: URL.self) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        if OutroLibrary.isImage(url) {
                            if model.hasVideo { model.addOutro(imageAt: url) }
                        } else {
                            await model.open(url)
                        }
                    }
                }
                return true
            }
            if p.canLoadObject(ofClass: NSString.self) {
                _ = p.loadObject(ofClass: NSString.self) { obj, _ in
                    guard let text = (obj as? NSString).map({ String($0) }) else { return }
                    Task { @MainActor in _ = model.handleOutroDrop(text) }
                }
                return true
            }
        }
        return false
    }
}

// MARK: - Outro tab

struct OutroInspector: View {
    @EnvironmentObject var model: EditorModel
    @ObservedObject private var library = OutroLibrary.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorActions {
                ToolButton("Add Logo…", icon: "photo.badge.plus") { chooseImage() }
                    .help("Choose a PNG (ideally with a transparent background) or JPG")
                Spacer()
                if model.project.outro != nil {
                    ToolButton("Preview", icon: "play.fill") { model.previewOutro() }
                }
            }

            InspectorSection("This Sermon’s Outro", icon: "play.rectangle", isModified: model.project.outro != nil) {
                if model.project.outro != nil {
                    current
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "rectangle.dashed.badge.record")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(Theme.textFaint)
                        Text("No outro yet")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.textDim)
                        HelpText("Drag a saved outro onto the timeline, or drop a logo there (PNG with a transparent background, or JPG). It plays after the sermon’s End point.")
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            }

            InspectorSection("Saved Outros", icon: "tray.full") {
                if library.items.isEmpty {
                    HelpText("Logos you add are saved here, ready for next week.")
                } else {
                    VStack(spacing: 6) {
                        ForEach(library.items) { item in row(item) }
                    }
                    HelpText("Drag one onto the timeline, or click Add. Star one to add it to every new sermon automatically.")
                }
            }
        }
    }

    private var bumper: Binding<OutroBumper> {
        Binding(get: { model.project.outro ?? OutroBumper() }, set: { model.project.outro = $0 })
    }

    @ViewBuilder private var current: some View {
        let b = bumper
        OutroPicture(bumper: b.wrappedValue, time: model.outroTime ?? b.wrappedValue.duration * 0.6)
            .aspectRatio(aspect, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.hairline, lineWidth: 1))
            .onTapGesture { model.previewOutro() }
            .help("Click to preview")

        HStack {
            Text("Name").font(Theme.label).foregroundStyle(Theme.text.opacity(0.85))
            TextField("Outro", text: b.name)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
        }
        AdjustSlider(title: "Length", value: b.duration, range: 2...20, defaultValue: 6,
                     format: { String(format: "%.1f s", $0) })
        PickerRow(title: "Motion", selection: b.zoom, items: OutroZoom.allCases, tag: { $0 }, label: { $0.label })
        if b.wrappedValue.zoom != .none {
            AdjustSlider(title: "Zoom Amount", value: b.zoomAmount, range: 0.02...0.4, defaultValue: 0.12,
                         format: { String(format: "%.0f%%", $0 * 100) },
                         help: "How much bigger (or smaller) the logo gets over the whole outro")
        }
        AdjustSlider(title: "Logo Size", value: b.logoSize, range: 0.15...0.9, defaultValue: 0.5,
                     format: { String(format: "%.0f%%", $0 * 100) })
        PickerRow(title: "Background", selection: b.background, items: OutroBackground.allCases,
                  tag: { $0 }, label: { $0.label })
        AdjustSlider(title: "Fade In", value: b.fadeIn, range: 0...3, defaultValue: 1,
                     format: { String(format: "%.1f s", $0) })
        AdjustSlider(title: "Fade Out", value: b.fadeOut, range: 0...3, defaultValue: 1.5,
                     format: { String(format: "%.1f s", $0) })
        HStack {
            Button {
                library.store(b.wrappedValue)
            } label: { Label("Save to Saved Outros", systemImage: "tray.and.arrow.down") }
            .buttonStyle(SecondaryButtonStyle())
            .help("Keep these settings for next week")
            Spacer()
            Button("Remove") { model.removeOutro() }
                .buttonStyle(SecondaryButtonStyle())
        }
        HelpText("The outro is added after the End point in the video export. The audio-only (podcast) file doesn’t include it.")
    }

    private var aspect: CGFloat {
        guard let n = model.info?.naturalSize, n.height > 0 else { return 16 / 9 }
        return n.width / n.height
    }

    private func row(_ item: OutroBumper) -> some View {
        let isDefault = library.defaultID == item.id
        let inUse = model.project.outro?.id == item.id
        return HStack(spacing: 10) {
            OutroPicture(bumper: item, time: item.duration * 0.6)
                .frame(width: 64, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.hairline, lineWidth: 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text("\(String(format: "%.0f", item.duration)) s · \(item.zoom.label)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textFaint)
            }
            Spacer(minLength: 4)
            Button {
                library.setDefault(isDefault ? nil : item.id)
            } label: {
                Image(systemName: isDefault ? "star.fill" : "star")
            }
            .buttonStyle(.plain)
            .foregroundStyle(isDefault ? Theme.accent : Theme.textFaint)
            .help(isDefault ? "Added to every new sermon. Click to stop." : "Add to every new sermon automatically")
            Button(inUse ? "Added" : "Add") { model.useOutro(item) }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(!model.hasVideo || inUse)
            Button {
                library.remove(item.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.textFaint)
            .help("Remove from Saved Outros (sermons already using it keep it)")
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(inUse ? Theme.raised : Theme.well))
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: ("sermonedit-outro:" + item.id.uuidString) as NSString) }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Logo"
        panel.message = "A PNG with a transparent background works best. JPG works too."
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if model.hasVideo {
            model.addOutro(imageAt: url)
        } else {
            do { _ = try library.add(imageAt: url) } catch { model.alertMessage = error.localizedDescription }
        }
    }
}
