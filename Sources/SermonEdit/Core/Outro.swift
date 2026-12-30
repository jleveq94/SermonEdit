import AppKit
import Foundation
import UniformTypeIdentifiers

// MARK: - Outro bumper

/// A logo card added after the end of the sermon: the image on a coloured
/// background, slowly zooming, fading in from black and out to black.
struct OutroBumper: Codable, Equatable, Identifiable {
    /// The saved outro (library preset) it came from.
    var id = UUID()
    var name = "Outro"
    var imagePath = ""
    var duration: Double = 6          // seconds
    var zoom: OutroZoom = .zoomIn
    var zoomAmount: Double = 0.12     // 0.12 = 12 % bigger (or smaller) by the end
    var logoSize: Double = 0.5        // logo height as a share of the frame height
    var background: OutroBackground = .black
    var fadeIn: Double = 1.0          // from black
    var fadeOut: Double = 1.5         // to black

    init(name: String = "Outro", imagePath: String = "") {
        self.name = name
        self.imagePath = imagePath
    }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func d<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        id = d(.id, id); name = d(.name, name); imagePath = d(.imagePath, imagePath)
        duration = d(.duration, duration); zoom = d(.zoom, zoom); zoomAmount = d(.zoomAmount, zoomAmount)
        logoSize = d(.logoSize, logoSize); background = d(.background, background)
        fadeIn = d(.fadeIn, fadeIn); fadeOut = d(.fadeOut, fadeOut)
    }

    /// How the bumper looks `t` seconds in. Shared by the preview and the export,
    /// so they always match.
    struct Frame: Equatable {
        /// Logo zoom (1 = the size set by `logoSize`).
        var scale: Double
        /// Brightness of the whole card over black (fades in and out).
        var opacity: Double
    }

    func frame(at t: Double) -> Frame {
        let d = max(duration, 0.1)
        let time = min(max(t, 0), d)
        let p = time / d
        let eased = 0.5 - 0.5 * cos(Double.pi * p)          // slow start and finish
        let scale: Double
        switch zoom {
        case .none: scale = 1
        case .zoomIn: scale = 1 + zoomAmount * eased
        case .zoomOut: scale = 1 + zoomAmount * (1 - eased)
        }
        let fIn = fadeIn > 0.001 ? min(1, time / fadeIn) : 1
        let fOut = fadeOut > 0.001 ? min(1, (d - time) / fadeOut) : 1
        return Frame(scale: scale, opacity: max(0, min(fIn, fOut)))
    }

    /// The logo's rectangle in a frame of `size` (y up, as in Core Image), before zooming.
    static func logoRect(imageSize: CGSize, in size: CGSize, logoSize: Double) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let box = CGSize(width: size.width * 0.8, height: size.height * logoSize)
        let s = min(box.width / imageSize.width, box.height / imageSize.height)
        let w = imageSize.width * s, h = imageSize.height * s
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    var imageURL: URL { URL(fileURLWithPath: imagePath) }
    var imageExists: Bool { !imagePath.isEmpty && FileManager.default.fileExists(atPath: imagePath) }
}

enum OutroZoom: String, Codable, CaseIterable, Identifiable {
    case none, zoomIn, zoomOut
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: return "No zoom"
        case .zoomIn: return "Slow zoom in"
        case .zoomOut: return "Slow zoom out"
        }
    }
}

enum OutroBackground: String, Codable, CaseIterable, Identifiable {
    case black, white, chapelGreen, parchment
    var id: String { rawValue }
    var label: String {
        switch self {
        case .black: return "Black"
        case .white: return "White"
        case .chapelGreen: return "Chapel Green"
        case .parchment: return "Parchment"
        }
    }
    /// sRGB, 0...1.
    var rgb: (r: Double, g: Double, b: Double) {
        switch self {
        case .black: return (0, 0, 0)
        case .white: return (1, 1, 1)
        case .chapelGreen: return (0.125, 0.247, 0.216)
        case .parchment: return (0.969, 0.953, 0.914)
        }
    }
}

// MARK: - Saved outros

/// Outro bumpers saved for reuse every week. Images are copied into
/// Application Support, so a saved outro keeps working if the original file moves.
@MainActor
final class OutroLibrary: ObservableObject {
    static let shared = OutroLibrary()

    @Published private(set) var items: [OutroBumper] = []
    /// Added automatically to every new project.
    @Published private(set) var defaultID: UUID?

    private static let defaultKey = "defaultOutroID"

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("SermonEdit/Outros", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("Images"), withIntermediateDirectories: true)
        return dir
    }
    private static var listFile: URL { folder.appendingPathComponent("outros.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.listFile),
           let list = try? JSONDecoder().decode([OutroBumper].self, from: data) {
            items = list
        }
        defaultID = UserDefaults.standard.string(forKey: Self.defaultKey).flatMap(UUID.init(uuidString:))
        if let id = defaultID, !items.contains(where: { $0.id == id }) { setDefault(nil) }
    }

    var defaultBumper: OutroBumper? { items.first { $0.id == defaultID } }

    func item(_ id: UUID) -> OutroBumper? { items.first { $0.id == id } }

    static func isImage(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }

    /// Saves a new outro made from an image file (PNG with a transparent background, JPG, …).
    func add(imageAt url: URL) throws -> OutroBumper {
        guard Self.isImage(url), NSImage(contentsOf: url) != nil else {
            throw NSError(domain: "SermonEdit", code: 60, userInfo: [NSLocalizedDescriptionKey:
                "“\(url.lastPathComponent)” isn’t an image SermonEdit can use. Use a PNG (ideally with a transparent background) or a JPG."])
        }
        var b = OutroBumper(name: url.deletingPathExtension().lastPathComponent)
        let copy = Self.folder.appendingPathComponent("Images/\(b.id.uuidString).\(url.pathExtension.lowercased())")
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: url, to: copy)
        b.imagePath = copy.path
        items.append(b)
        save()
        return b
    }

    /// Updates a saved outro (or saves it, if it isn't in the library).
    func store(_ b: OutroBumper) {
        if let i = items.firstIndex(where: { $0.id == b.id }) { items[i] = b } else { items.append(b) }
        save()
    }

    /// Removes it from the library. The image is kept, because projects may still use it.
    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        if defaultID == id { setDefault(nil) }
        save()
    }

    func setDefault(_ id: UUID?) {
        defaultID = id
        UserDefaults.standard.set(id?.uuidString, forKey: Self.defaultKey)
    }

    private func save() {
        if let data = try? JSONEncoder.pretty.encode(items) { try? data.write(to: Self.listFile, options: .atomic) }
    }
}

/// Decoded outro images for the preview (the export loads its own copy).
enum OutroImageCache {
    private static let cache = NSCache<NSString, NSImage>()
    static func image(_ path: String) -> NSImage? {
        guard !path.isEmpty else { return nil }
        if let img = cache.object(forKey: path as NSString) { return img }
        guard let img = NSImage(contentsOfFile: path) else { return nil }
        cache.setObject(img, forKey: path as NSString)
        return img
    }
}
