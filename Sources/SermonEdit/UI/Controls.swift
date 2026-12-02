import SwiftUI

/// Labelled slider. Double-click the label to reset.
struct AdjustSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var defaultValue: Double = 0
    var format: (Double) -> String = { String(format: "%+.0f", $0 * 100) }
    var help: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value))
                    .monospacedDigit()
                    .foregroundStyle(abs(value - defaultValue) < 0.0001 ? .secondary : .primary)
            }
            .font(.callout)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { value = defaultValue }
            Slider(value: $value, in: range)
                .controlSize(.small)
        }
        .help(help ?? "Double-click the name to reset")
    }
}

struct Panel<Content: View>: View {
    let title: String
    var systemImage: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).foregroundStyle(.secondary) }
                Text(title).font(.headline)
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct HelpText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Colour wheel for shadows / midtones / highlights.
struct ColorWheel: View {
    let title: String
    @Binding var value: WheelValue

    private static let hues: [Color] = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
        let c = ColorMath.hueColor($0)
        return Color(red: c.0, green: c.1, blue: c.2)
    }

    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.caption.bold())
            GeometryReader { geo in
                let size = min(geo.size.width, geo.size.height)
                let r = size / 2
                ZStack {
                    Circle().fill(AngularGradient(colors: Self.hues, center: .center))
                    Circle().fill(RadialGradient(colors: [Color(white: 0.5), Color(white: 0.5).opacity(0)],
                                                 center: .center, startRadius: 0, endRadius: r))
                    Circle().stroke(Color.primary.opacity(0.3), lineWidth: 1)
                    Circle()
                        .stroke(Color.white, lineWidth: 2)
                        .background(Circle().fill(Color.black.opacity(0.25)))
                        .frame(width: 12, height: 12)
                        .position(x: r + CGFloat(value.x) * r, y: r + CGFloat(value.y) * r)
                }
                .frame(width: size, height: size)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    var dx = Double((g.location.x - r) / r)
                    var dy = Double((g.location.y - r) / r)
                    let len = (dx * dx + dy * dy).squareRoot()
                    if len > 1 { dx /= len; dy /= len }
                    // Fine control: the wheel is gentle near the centre.
                    value.x = dx
                    value.y = dy
                })
            }
            .aspectRatio(1, contentMode: .fit)
            Slider(value: $value.master, in: -1...1)
                .controlSize(.mini)
                .help("Brightness of this range")
            Button("Reset") { value = WheelValue() }
                .buttonStyle(.link)
                .font(.caption)
                .disabled(value.isNeutral)
        }
    }
}
