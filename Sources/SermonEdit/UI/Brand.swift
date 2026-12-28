import AppKit
import CoreText
import SwiftUI

// MARK: - Brand
//
// SermonEdit is the sister app of SermonRecord. Its brand uses the same fonts and
// badge style, with navy where SermonRecord uses burgundy:
//   Navy #1F2B45 · Cream #F8F2EA · Honey #E3B27A · Copper #96582A
//   Marcellus for headings, Josefin Sans in spaced capitals for labels.

enum Brand {
    static let navy = Color(red: 0.122, green: 0.169, blue: 0.271)     // #1F2B45
    static let cream = Color(red: 0.973, green: 0.949, blue: 0.918)    // #F8F2EA
    static let honey = Color(red: 0.890, green: 0.698, blue: 0.478)    // #E3B27A
    static let copper = Color(red: 0.588, green: 0.345, blue: 0.165)   // #96582A

    /// Registers the bundled fonts (Resources/Fonts, SIL Open Font License) for
    /// this process. Falls back to the source tree when run with `swift run`.
    /// If the fonts can't be found, `Font.custom` quietly uses the system font.
    static func registerFonts() {
        var dirs: [URL] = []
        if let res = Bundle.main.resourceURL { dirs.append(res.appendingPathComponent("Fonts")) }
        dirs.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/Fonts"))
        for dir in dirs {
            guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            else { continue }
            let fonts = files.filter { $0.pathExtension.lowercased() == "ttf" }
            guard !fonts.isEmpty else { continue }
            for url in fonts {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)   // "already registered" is fine
            }
            return
        }
    }

    /// Marcellus, the serif used for the wordmark and headings.
    static func serif(_ size: CGFloat) -> Font { .custom("Marcellus-Regular", size: size) }

    /// Josefin Sans. Use with `.tracking` for spaced-capital labels.
    static func sans(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch weight {
        case .bold, .heavy, .black: return .custom("JosefinSans-Bold", size: size)
        case .semibold, .medium: return .custom("JosefinSans-SemiBold", size: size)
        default: return .custom("JosefinSans-Regular", size: size)
        }
    }
}

// MARK: - Emblem

/// The SermonEdit badge: a cream disc with a thin outer ring, holding a cross with
/// rays above a video frame and play button. Same geometry as the brand files
/// (a 300 × 300 grid), so it matches the Canva logo exactly.
struct EmblemView: View {
    var disc: Color = Brand.cream
    var ink: Color = Brand.navy

    var body: some View {
        ZStack {
            EmblemDiscShape().fill(disc, style: FillStyle(eoFill: true))
            EmblemGlyphShape().fill(ink)                                    // overlapping bars: non-zero fill
            EmblemFrameShape().fill(ink, style: FillStyle(eoFill: true))    // outline: outer minus inner
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Outer ring (r 150 → 144) and inner disc (r 135).
struct EmblemDiscShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 300
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        for r in [150.0, 144.0, 135.0] {
            p.addEllipse(in: CGRect(x: c.x - r * s, y: c.y - r * s, width: 2 * r * s, height: 2 * r * s))
        }
        return p
    }
}

struct EmblemGlyphShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 300
        let o = CGPoint(x: rect.midX - 150 * s, y: rect.midY - 150 * s)
        func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect {
            CGRect(x: o.x + x * s, y: o.y + y * s, width: w * s, height: h * s)
        }
        var p = Path()
        // Cross
        p.addRoundedRect(in: r(144, 36, 12, 116), cornerSize: CGSize(width: 6 * s, height: 6 * s))
        p.addRoundedRect(in: r(120, 62, 60, 12), cornerSize: CGSize(width: 6 * s, height: 6 * s))
        // Rays either side of the cross
        for (x, y, h) in [(107.0, 100.0, 38.0), (182.0, 100.0, 38.0), (80.0, 114.0, 20.0), (209.0, 114.0, 20.0)] {
            p.addRoundedRect(in: r(x, y, 11, h), cornerSize: CGSize(width: 5.5 * s, height: 5.5 * s))
        }
        // Play button (sits inside the video frame)
        p.move(to: CGPoint(x: o.x + 138 * s, y: o.y + 180 * s))
        p.addLine(to: CGPoint(x: o.x + 172 * s, y: o.y + 199 * s))
        p.addLine(to: CGPoint(x: o.x + 138 * s, y: o.y + 218 * s))
        p.closeSubpath()
        return p
    }
}

/// The video frame outline; fill with even-odd so the inner rectangle is cut out.
struct EmblemFrameShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 300
        let o = CGPoint(x: rect.midX - 150 * s, y: rect.midY - 150 * s)
        var p = Path()
        p.addRoundedRect(in: CGRect(x: o.x + 62 * s, y: o.y + 158 * s, width: 176 * s, height: 82 * s),
                         cornerSize: CGSize(width: 14 * s, height: 14 * s))
        p.addRoundedRect(in: CGRect(x: o.x + 74 * s, y: o.y + 170 * s, width: 152 * s, height: 58 * s),
                         cornerSize: CGSize(width: 4 * s, height: 4 * s))
        return p
    }
}

// MARK: - Wordmark

/// "SERMON" in Marcellus over "EDIT" in spaced Josefin Sans, as in the brand guide.
struct Wordmark: View {
    var size: CGFloat = 40
    var color: Color = Brand.cream
    var accent: Color = Brand.honey

    var body: some View {
        VStack(spacing: size * 0.06) {
            Text("SERMON")
                .font(Brand.serif(size))
                .tracking(size * 0.05)
                .foregroundStyle(color)
            Text("EDIT")
                .font(Brand.sans(size * 0.43))
                .tracking(size * 0.43 * 0.46)
                .foregroundStyle(accent)
                .padding(.leading, size * 0.43 * 0.46)   // balance the trailing tracking
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("SermonEdit")
    }
}

/// Small horizontal lockup for toolbars: emblem + "SERMON EDIT" on one line.
struct BrandMark: View {
    var height: CGFloat = 20

    var body: some View {
        HStack(spacing: height * 0.4) {
            EmblemView().frame(width: height, height: height)
            HStack(spacing: height * 0.28) {
                Text("SERMON").font(Brand.serif(height * 0.72)).tracking(height * 0.04)
                    .foregroundStyle(Theme.text)
                Text("EDIT").font(Brand.sans(height * 0.5, weight: .semibold)).tracking(height * 0.2)
                    .foregroundStyle(Theme.accent)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("SermonEdit")
    }
}
