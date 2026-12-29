import SwiftUI

// MARK: - Theme

/// Brand palette for the editor: Editor Ink and Chapel Green surfaces, warm
/// cream text and Warm Gold accents, from the SermonEdit logo.
///
/// The area right around the picture (`viewerSurround`) stays neutral grey on
/// purpose: a coloured surround shifts how skin tones look, so colour decisions
/// are made against neutral, like in pro grading suites.
enum Theme {
    static let window = Brand.ink                                           // #141E1B
    static let panel = Color(red: 0.094, green: 0.149, blue: 0.133)        // #182622
    static let raised = Color(red: 0.125, green: 0.204, blue: 0.180)       // #20342E
    static let raisedHover = Color(red: 0.157, green: 0.255, blue: 0.224)  // #284139
    static let well = Color(red: 0.051, green: 0.082, blue: 0.075)         // #0D1513
    static let viewerSurround = Color(red: 0.075, green: 0.075, blue: 0.080)
    static let hairline = Brand.cream.opacity(0.08)
    static let hairlineStrong = Brand.cream.opacity(0.15)

    static let text = Brand.cream.opacity(0.92)
    static let textDim = Brand.cream.opacity(0.60)
    static let textFaint = Brand.cream.opacity(0.36)

    static let accent = Brand.gold
    static let accentDeep = Color(red: 0.792, green: 0.596, blue: 0.333)   // deeper gold, for gradients
    static let copper = Brand.bronze
    /// Text and icons drawn on top of the gold accent.
    static let onAccent = Color(red: 0.125, green: 0.204, blue: 0.169)     // #20342B, as on the brand's gold keys
    static let danger = Color(red: 0.886, green: 0.392, blue: 0.353)       // muted brick
    static let trim = Color(red: 0.580, green: 0.800, blue: 0.627)         // sage
    static let titleLane = Color(red: 0.553, green: 0.659, blue: 0.851)    // dusty blue

    static let mono = Font.system(size: 11, weight: .medium, design: .monospaced)
    static let label = Font.system(size: 11.5)
    /// Spaced-capital section headers.
    static let sectionTitle = Brand.sans(11.5, weight: .semibold)
    /// Sheet and window headings in Cormorant Garamond (set a little larger: it runs small).
    static func heading(_ size: CGFloat = 19) -> Font { Brand.serif(size * 1.2) }
}

// MARK: - Professional slider

/// Thin-track slider. The fill grows from the default value (centre for
/// bipolar controls), the value turns honey when changed, double-click the
/// name or click ↺ to reset.
struct AdjustSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var defaultValue: Double = 0
    var format: (Double) -> String = { String(format: "%+.0f", $0 * 100) }
    var help: String?

    @State var hovering = false
    @State var dragging = false

    private var span: Double { range.upperBound - range.lowerBound }
    private var changed: Bool { abs(value - defaultValue) > span * 0.0005 }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(Theme.label)
                    .foregroundStyle(Theme.text.opacity(0.85))
                Spacer(minLength: 4)
                if changed {
                    Button { withAnimation(.easeOut(duration: 0.15)) { value = defaultValue } } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Theme.textDim)
                    }
                    .buttonStyle(.plain)
                    .opacity(hovering ? 1 : 0)
                    .help("Reset")
                }
                Text(format(value))
                    .font(Theme.mono)
                    .foregroundStyle(changed ? Theme.accent : Theme.textDim)
                    .frame(minWidth: 54, alignment: .trailing)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { value = defaultValue }

            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                let frac: (Double) -> CGFloat = { CGFloat((min(max($0, range.lowerBound), range.upperBound) - range.lowerBound) / span) }
                let x = frac(value) * w
                let x0 = frac(defaultValue) * w
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.well)
                        .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
                        .frame(height: 4)
                    Rectangle()
                        .fill(LinearGradient(colors: [Theme.accentDeep, Theme.accent], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(abs(x - x0), 0), height: 4)
                        .offset(x: min(x, x0))
                        .opacity(changed ? 1 : 0)
                    if x0 > 1 && x0 < w - 1 {
                        Rectangle()
                            .fill(Theme.textFaint)
                            .frame(width: 1, height: 8)
                            .offset(x: x0 - 0.5)
                    }
                    Circle()
                        .fill(Brand.cream)
                        .frame(width: dragging || hovering ? 13 : 11, height: dragging || hovering ? 13 : 11)
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                        .overlay(Circle().stroke(changed ? Theme.accent : Color.clear, lineWidth: 1.5))
                        .offset(x: x - (dragging || hovering ? 6.5 : 5.5))
                }
                .frame(width: w, height: 16)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            dragging = true
                            let f = Double(min(max(g.location.x / w, 0), 1))
                            var v = range.lowerBound + f * span
                            // Gentle snap to the default so "zero" is easy to hit.
                            if abs(v - defaultValue) < span * 0.015 { v = defaultValue }
                            value = v
                        }
                        .onEnded { _ in dragging = false }
                )
            }
            .frame(height: 16)
        }
        .onHover { hovering = $0 }
        .help(help ?? "Double-click the name to reset")
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

// MARK: - Inspector section

/// Collapsible inspector section with an uppercase header and optional reset.
struct InspectorSection<Content: View>: View {
    let title: String
    let icon: String
    /// On/off switch for the whole section (nil = no switch). Off keeps the
    /// settings but doesn't apply them, to compare before and after.
    var isOn: Binding<Bool>?
    var isModified: Bool
    var onReset: (() -> Void)?
    let content: Content

    @State var expanded = true
    @State var hovering = false

    init(_ title: String, icon: String, isOn: Binding<Bool>? = nil, isModified: Bool = false,
         onReset: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.isOn = isOn
        self.isModified = isModified
        self.onReset = onReset
        self.content = content()
    }

    private var enabled: Bool { isOn?.wrappedValue ?? true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Theme.textFaint)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 10)
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isModified && enabled ? Theme.accent : Theme.textDim)
                    .frame(width: 16)
                Text(title.uppercased())
                    .font(Theme.sectionTitle)
                    .tracking(1.6)
                    .foregroundStyle(hovering ? Theme.text : Theme.textDim)
                    .strikethrough(!enabled, color: Theme.textFaint)
                if isModified && enabled {
                    Circle().fill(Theme.accent).frame(width: 5, height: 5)
                }
                if !enabled {
                    Text("OFF")
                        .font(Brand.sans(9, weight: .semibold))
                        .tracking(1)
                        .foregroundStyle(Theme.textFaint)
                }
                Spacer()
                if let onReset, isModified {
                    Button("Reset") { withAnimation(.easeOut(duration: 0.15)) { onReset() } }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.textDim)
                        .opacity(hovering ? 1 : 0.0)
                }
                if let isOn {
                    Toggle("", isOn: isOn)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .tint(Theme.accent)
                        .help(enabled ? "Switch off \(title) to hear or see the result without it"
                                      : "Switch \(title) back on")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() } }
            .onHover { hovering = $0 }

            if expanded {
                VStack(alignment: .leading, spacing: 14) {
                    content
                }
                .opacity(enabled ? 1 : 0.45)
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 16)
                .transition(.opacity)
            }
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }
}

/// Rounded card used in sheets and lists.
struct Card<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.raised.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.hairline, lineWidth: 1))
    }
}

struct HelpText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.textFaint)
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(1.5)
    }
}

/// Label + switch row.
struct SwitchRow: View {
    let title: String
    @Binding var isOn: Bool
    var help: String?

    var body: some View {
        HStack {
            Text(title)
                .font(Theme.label)
                .foregroundStyle(Theme.text.opacity(isOn ? 0.9 : 0.7))
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(Theme.accent)
        }
        .help(help ?? title)
    }
}

/// Label + menu picker row.
struct PickerRow<T: Hashable, Item: Identifiable & Hashable>: View {
    let title: String
    @Binding var selection: T
    let items: [Item]
    let tag: (Item) -> T
    let label: (Item) -> String

    var body: some View {
        HStack {
            Text(title)
                .font(Theme.label)
                .foregroundStyle(Theme.text.opacity(0.85))
            Spacer()
            Picker("", selection: $selection) {
                ForEach(items) { Text(label($0)).tag(tag($0)) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        }
    }
}

// MARK: - Buttons

struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key)
            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.textDim)
            .padding(.horizontal, 4)
            .frame(minWidth: 17, minHeight: 16)
            .background(RoundedRectangle(cornerRadius: 3.5).fill(Theme.well))
            .overlay(RoundedRectangle(cornerRadius: 3.5).stroke(Theme.hairlineStrong, lineWidth: 1))
    }
}

/// Toolbar-style button with icon, label and optional shortcut keycap.
struct ToolButton: View {
    let title: String
    let icon: String
    var key: String?
    var tint: Color = Theme.text
    var prominent = false
    let action: () -> Void

    @State var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, icon: String, key: String? = nil, tint: Color = Theme.text, prominent: Bool = false,
         action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.key = key
        self.tint = tint
        self.prominent = prominent
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                if let key { KeyCap(key) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(prominent ? tint : Theme.text.opacity(isEnabled ? 0.9 : 0.35))
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(prominent ? tint.opacity(hovering ? 0.28 : 0.2) : (hovering ? Theme.raisedHover : Theme.raised))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(prominent ? tint.opacity(0.55) : Theme.hairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Borderless circular icon button (transport controls).
struct IconButton: View {
    let icon: String
    var size: CGFloat = 13
    var isActive = false
    var help: String
    let action: () -> Void

    @State var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(isActive ? Theme.accent : (hovering ? Theme.text : Theme.textDim))
                .frame(width: 30, height: 30)
                .background(Circle().fill(hovering || isActive ? Theme.raised : Color.clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Honey primary action button.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(configuration: configuration)
    }

    private struct PrimaryButtonBody: View {
        let configuration: ButtonStyle.Configuration
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.onAccent.opacity(isEnabled ? 1 : 0.5))
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(LinearGradient(colors: [Theme.accent, Theme.accentDeep], startPoint: .top, endPoint: .bottom))
                        .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)
                )
        }
    }
}

/// Neutral secondary button.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(configuration.isPressed ? Theme.raisedHover : Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.hairline, lineWidth: 1))
    }
}

// MARK: - Level meter

/// Stereo peak meter (green → yellow → red) with peak-hold ticks.
struct LevelMeterView: View {
    let meter: LevelMeter
    var vertical = false
    var thickness: CGFloat = 5

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
            let r = meter.read()
            let layout = vertical ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))
            layout {
                bar(level: r.level.0, peak: r.peak.0)
                bar(level: r.level.1, peak: r.peak.1)
            }
        }
    }

    private func fraction(_ db: Double) -> CGFloat {
        CGFloat((db - LevelMeter.floor) / -LevelMeter.floor).clamped(to: 0...1)
    }

    private func bar(level: Double, peak: Double) -> some View {
        GeometryReader { geo in
            let length = vertical ? geo.size.height : geo.size.width
            let gradient = LinearGradient(
                stops: [
                    .init(color: Color(red: 0.30, green: 0.80, blue: 0.48), location: 0),
                    .init(color: Color(red: 0.30, green: 0.80, blue: 0.48), location: 0.70),
                    .init(color: Color(red: 0.98, green: 0.80, blue: 0.30), location: 0.85),
                    .init(color: Theme.danger, location: 1),
                ],
                startPoint: vertical ? .bottom : .leading,
                endPoint: vertical ? .top : .trailing)
            ZStack(alignment: vertical ? .bottom : .leading) {
                RoundedRectangle(cornerRadius: 1.5).fill(Theme.well)
                gradient
                    .mask(alignment: vertical ? .bottom : .leading) {
                        Rectangle().frame(
                            width: vertical ? nil : length * fraction(level),
                            height: vertical ? length * fraction(level) : nil)
                    }
                Rectangle()
                    .fill(peak > -1 ? Theme.danger : Color.white.opacity(0.8))
                    .frame(width: vertical ? nil : 1.5, height: vertical ? 1.5 : nil)
                    .offset(x: vertical ? 0 : max(0, length * fraction(peak) - 1.5),
                            y: vertical ? -max(0, length * fraction(peak) - 1.5) : 0)
                    .opacity(peak > LevelMeter.floor + 1 ? 1 : 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: 1.5))
        }
        .frame(width: vertical ? thickness : nil, height: vertical ? nil : thickness)
    }
}

extension Comparable {
    func clamped(to r: ClosedRange<Self>) -> Self { min(max(self, r.lowerBound), r.upperBound) }
}

// MARK: - Colour wheel

/// Shadows / midtones / highlights wheel. Drag the puck toward a colour;
/// the slider below changes the brightness of that range.
struct ColorWheel: View {
    let title: String
    @Binding var value: WheelValue

    @State var hovering = false

    private static let hues: [Color] = stride(from: 0.0, through: 1.0, by: 1.0 / 24).map {
        let c = ColorMath.hueColor($0)
        // Slightly muted, like grading-suite wheels.
        return Color(red: 0.25 + c.0 * 0.6, green: 0.25 + c.1 * 0.6, blue: 0.25 + c.2 * 0.6)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                Text(title.uppercased())
                    .font(Brand.sans(10.5, weight: .semibold))
                    .tracking(1.3)
                    .foregroundStyle(value.isNeutral ? Theme.textDim : Theme.accent)
                if !value.isNeutral {
                    Button { withAnimation(.easeOut(duration: 0.15)) { value = WheelValue() } } label: {
                        Image(systemName: "arrow.counterclockwise").font(.system(size: 8, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.textDim)
                    .help("Reset")
                }
            }
            GeometryReader { geo in
                let size = min(geo.size.width, geo.size.height)
                let r = size / 2
                ZStack {
                    Circle().fill(Theme.well)
                    Circle()
                        .strokeBorder(AngularGradient(colors: Self.hues, center: .center), lineWidth: 5)
                    Circle()
                        .fill(AngularGradient(colors: Self.hues, center: .center))
                        .padding(7)
                        .opacity(0.22)
                    Circle()
                        .fill(RadialGradient(colors: [Theme.well.opacity(0.95), Theme.well.opacity(0)],
                                             center: .center, startRadius: 0, endRadius: r * 0.85))
                        .padding(7)
                    // Crosshair
                    Rectangle().fill(Theme.hairlineStrong).frame(width: size * 0.5, height: 1)
                    Rectangle().fill(Theme.hairlineStrong).frame(width: 1, height: size * 0.5)
                    // Line from centre to puck
                    Path { p in
                        p.move(to: CGPoint(x: r, y: r))
                        p.addLine(to: CGPoint(x: r + CGFloat(value.x) * (r - 9), y: r + CGFloat(value.y) * (r - 9)))
                    }
                    .stroke(Theme.accent.opacity(0.6), lineWidth: 1)
                    Circle()
                        .fill(Brand.cream)
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Theme.accent, lineWidth: value.isNeutral ? 0 : 2))
                        .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                        .position(x: r + CGFloat(value.x) * (r - 9), y: r + CGFloat(value.y) * (r - 9))
                }
                .frame(width: size, height: size)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    let usable = Double(r - 9)
                    var dx = Double(g.location.x - r) / usable
                    var dy = Double(g.location.y - r) / usable
                    let len = (dx * dx + dy * dy).squareRoot()
                    if len > 1 { dx /= len; dy /= len }
                    if len < 0.06 { dx = 0; dy = 0 }   // snap to neutral
                    value.x = dx
                    value.y = dy
                })
                .onTapGesture(count: 2) { value.x = 0; value.y = 0 }
            }
            .aspectRatio(1, contentMode: .fit)

            MiniSlider(value: $value.master)
        }
    }
}

/// Compact bipolar slider used under the colour wheels.
struct MiniSlider: View {
    @Binding var value: Double

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                let x = CGFloat((value + 1) / 2) * w
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.well).frame(height: 3)
                    Rectangle().fill(Theme.accent)
                        .frame(width: abs(x - w / 2), height: 3)
                        .offset(x: min(x, w / 2))
                    Rectangle().fill(Theme.textFaint).frame(width: 1, height: 6).offset(x: w / 2 - 0.5)
                    Circle().fill(Brand.cream).frame(width: 9, height: 9).offset(x: x - 4.5)
                }
                .frame(width: w, height: 12)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    var v = Double(min(max(g.location.x / w, 0), 1)) * 2 - 1
                    if abs(v) < 0.03 { v = 0 }
                    value = v
                })
                .onTapGesture(count: 2) { value = 0 }
            }
            .frame(height: 12)
            Text(String(format: "%+.0f", value * 100))
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(abs(value) > 0.0005 ? Theme.accent : Theme.textFaint)
        }
        .help("Brightness of this range. Double-click to reset.")
    }
}
