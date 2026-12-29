import AppKit
import CoreText
import SwiftUI

// MARK: - Brand
//
// From the "SermonEdit Logo Design" Figma file: a gold steeple whose door is a
// playhead, on Chapel Green.
//   Chapel Green #203F37 · Warm Gold #E8BD78 · Parchment #F7F3E9 · Editor Ink #141E1B
//   Cormorant Garamond SemiBold (and SemiBold Italic for "Edit") for display type,
//   the system font for the interface.

enum Brand {
    static let green = Color(red: 0.125, green: 0.247, blue: 0.216)    // #203F37 Chapel Green
    static let gold = Color(red: 0.910, green: 0.741, blue: 0.471)     // #E8BD78 Warm Gold
    static let parchment = Color(red: 0.969, green: 0.953, blue: 0.914) // #F7F3E9 Parchment
    static let ink = Color(red: 0.078, green: 0.118, blue: 0.106)      // #141E1B Editor Ink
    /// Warm white for text on green (#FFF6E8).
    static let cream = Color(red: 1.0, green: 0.965, blue: 0.910)
    /// Deep warm brown from the brand's button art (#4D3C2D), for secondary accents.
    static let bronze = Color(red: 0.604, green: 0.451, blue: 0.255)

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

    /// Cormorant Garamond SemiBold, for the wordmark and headings.
    static func serif(_ size: CGFloat) -> Font { .custom("CormorantGaramond-SemiBold", size: size) }

    /// Cormorant Garamond SemiBold Italic (the "Edit" in the wordmark).
    static func serifItalic(_ size: CGFloat) -> Font { .custom("CormorantGaramond-SemiBoldItalic", size: size) }

    /// Interface type: the system font, as the brand guide asks.
    static func sans(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

// MARK: - Emblem

/// The SermonEdit steeple: a church outline with a cross, whose door is a
/// playhead. Line art, drawn with the same paths as the Figma file.
struct EmblemView: View {
    var color: Color = Brand.gold

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / SteeplePath.box.width, geo.size.height / SteeplePath.box.height)
            SteeplePath()
                .stroke(color, style: StrokeStyle(lineWidth: 7 * scale, lineCap: .round, lineJoin: .round))
        }
        .aspectRatio(SteeplePath.box.width / SteeplePath.box.height, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The steeple and playhead, in the Figma file's coordinates, scaled to fit.
struct SteeplePath: Shape {
    /// The drawing's bounds including the stroke (the Figma viewBox 209 1 142 194).
    static let box = CGRect(x: 209, y: 1, width: 142, height: 194)

    func path(in rect: CGRect) -> Path {
        let b = Self.box
        let s = min(rect.width / b.width, rect.height / b.height)
        let ox = rect.midX - b.width * s / 2, oy = rect.midY - b.height * s / 2
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + (x - b.minX) * s, y: oy + (y - b.minY) * s) }
        var p = Path()
        // Church outline, open at the door.
        p.move(to: pt(242, 169))
        for (x, y) in [(221.0, 169.0), (221, 103), (251, 82), (251, 72), (280, 34), (309, 72), (309, 82),
                       (339, 103), (339, 169), (276, 169)] {
            p.addLine(to: pt(x, y))
        }
        // Cross
        p.move(to: pt(280, 34)); p.addLine(to: pt(280, 12))
        p.move(to: pt(269, 21)); p.addLine(to: pt(291, 21))
        // Playhead (the door)
        p.move(to: pt(259, 184)); p.addLine(to: pt(259, 103)); p.addLine(to: pt(308, 125)); p.addLine(to: pt(259, 147))
        return p
    }
}

// MARK: - Wordmark

/// "Sermon" in Cormorant Garamond SemiBold, "Edit" in its italic, set tight.
struct Wordmark: View {
    var size: CGFloat = 40
    var color: Color = Brand.cream

    var body: some View {
        (Text("Sermon").font(Brand.serif(size)) + Text("Edit").font(Brand.serifItalic(size)))
            .tracking(-size * 0.045)
            .foregroundStyle(color)
            .fixedSize()
            .accessibilityLabel("SermonEdit")
    }
}

/// Small horizontal lockup for toolbars: steeple + wordmark on one line.
struct BrandMark: View {
    var height: CGFloat = 20

    var body: some View {
        HStack(spacing: height * 0.35) {
            EmblemView(color: Theme.accent).frame(height: height * 1.1)
            Wordmark(size: height * 1.05, color: Theme.text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("SermonEdit")
    }
}
