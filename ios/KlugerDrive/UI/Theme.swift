import SwiftUI

/// "1:04", without a leading zero or am/pm, in the phone's 12- or 24-hour style.
func clockText(_ d: Date) -> String {
    let s = d.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
    return s.hasPrefix("0") && !s.hasPrefix("00") ? String(s.dropFirst()) : s
}

extension Color {
    init(hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}

/// Colours borrowed from the Kluger's self-lit "Optitron" dials: warm white figures, amber light, a red-orange needle.
struct Palette {
    let night: Bool
    var ink: Color { Color(hex: night ? 0xF5F0E6 : 0x17202A) }
    var dim: Color { Color(hex: night ? 0xA3ADB5 : 0x55616C) }
    var panel: Color { night ? Color(hex: 0x151C23).opacity(0.90) : Color(hex: 0xFFFFFF).opacity(0.90) }
    var raised: Color { night ? Color.white.opacity(0.09) : Color(hex: 0x17202A).opacity(0.07) }
    var line: Color { night ? Color.white.opacity(0.10) : Color.black.opacity(0.08) }
    var amber: Color { Color(hex: night ? 0xFFB454 : 0xB65C00) }
    var needle: Color { Color(hex: 0xFF5A36) }
    var good: Color { Color(hex: night ? 0x67D39B : 0x147A4B) }
    var warn: Color { amber }
    var bad: Color { Color(hex: night ? 0xFF7A66 : 0xC32F1D) }
    var route: Color { Color(hex: 0x2F8CFF) }
    func level(_ l: HealthFinding.Level) -> Color { switch l { case .critical: bad; case .warning: warn; case .info: dim; case .ok: good } }
    func score(_ s: Int) -> Color { s >= 80 ? good : s >= 60 ? warn : bad }
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette(night: true) }
private struct TallKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var palette: Palette { get { self[PaletteKey.self] } set { self[PaletteKey.self] = newValue } }
    /// True when the phone is upright.
    var tall: Bool { get { self[TallKey.self] } set { self[TallKey.self] = newValue } }
}

extension Font {
    static func dial(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font { .system(size: size, weight: weight).width(.expanded).monospacedDigit() }
}

enum Wallpaper: String, Codable, CaseIterable, Identifiable {
    case coast, centre, karri, alpine
    var id: String { rawValue }
    var name: String { switch self { case .coast: "West Coast"; case .centre: "Red Centre"; case .karri: "Karri Forest"; case .alpine: "High Country" } }
    /// Sky top, sky low, sun, then hills from far to near.
    func colours(night: Bool) -> [UInt32] {
        switch (self, night) {
        case (.coast, true): [0x07131F, 0x1D3F52, 0xF2C48D, 0x16384A, 0x0F2A39, 0x081B27]
        case (.coast, false): [0x7DBBD6, 0xF7DDB9, 0xFFF3DA, 0x8DB9C2, 0x5E98A6, 0xD9BE93]
        case (.centre, true): [0x170B1C, 0x5B2333, 0xFFB46B, 0x47192A, 0x2F1020, 0x1B0914]
        case (.centre, false): [0x86B7DB, 0xF6CFA6, 0xFFF0CF, 0xD98B62, 0xBF6440, 0x96452C]
        case (.karri, true): [0x06120F, 0x1C3D31, 0xDCE7C0, 0x15332A, 0x0E251E, 0x071712]
        case (.karri, false): [0xA9CFC2, 0xEEF0D2, 0xFFFBE2, 0x8DB59A, 0x5C8E71, 0x37654C]
        case (.alpine, true): [0x0A0F1F, 0x323B62, 0xE4E8FF, 0x28305A, 0x1A2142, 0x0E132A]
        case (.alpine, false): [0x86A9D8, 0xE8E3F0, 0xFFFFFF, 0xA2AFD0, 0x7485B0, 0x4C5D8A]
        }
    }
}

/// Layered hills under a low sun, drawn in code so they fit any screen.
struct WallpaperView: View {
    let wallpaper: Wallpaper, night: Bool
    var body: some View {
        let c = wallpaper.colours(night: night)
        Canvas(rendersAsynchronously: true) { g, s in
            g.fill(Path(CGRect(origin: .zero, size: s)), with: .linearGradient(Gradient(colors: [Color(hex: c[0]), Color(hex: c[1])]), startPoint: .zero, endPoint: CGPoint(x: 0, y: s.height * 0.72)))
            let sun = CGPoint(x: s.width * 0.68, y: s.height * 0.42), r = min(s.width, s.height) * 0.10
            g.fill(Path(ellipseIn: CGRect(x: sun.x - r * 7, y: sun.y - r * 7, width: r * 14, height: r * 14)),
                   with: .radialGradient(Gradient(colors: [Color(hex: c[2]).opacity(night ? 0.34 : 0.7), Color(hex: c[2]).opacity(0)]), center: sun, startRadius: r * 0.6, endRadius: r * 7))
            g.fill(Path(ellipseIn: CGRect(x: sun.x - r, y: sun.y - r, width: r * 2, height: r * 2)), with: .color(Color(hex: c[2]).opacity(night ? 0.92 : 1)))
            if night {
                var seed: UInt64 = 7
                func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) }
                for _ in 0..<70 {
                    let x = rnd() * s.width, y = rnd() * s.height * 0.45, d = 0.6 + rnd() * 1.3
                    g.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)), with: .color(.white.opacity(0.15 + rnd() * 0.5)))
                }
            }
            for i in 0..<3 {
                let base = s.height * (0.52 + Double(i) * 0.15), amp = s.height * (wallpaper == .alpine ? 0.13 : wallpaper == .centre ? 0.045 : 0.07), k = Double(i) * 2.1
                var p = Path()
                p.move(to: CGPoint(x: 0, y: s.height))
                for x in stride(from: 0.0, through: s.width + 6, by: 6) {
                    let u = x / max(1, s.width) * (3.2 + Double(i))
                    p.addLine(to: CGPoint(x: x, y: base + amp * (sin(u * 1.7 + k) * 0.6 + sin(u * 3.9 + k * 2) * 0.28 + sin(u * 9.1 + k) * 0.06)))
                }
                p.addLine(to: CGPoint(x: s.width, y: s.height)); p.closeSubpath()
                g.fill(p, with: .color(Color(hex: c[3 + i])))
            }
        }
        .ignoresSafeArea()
    }
}

struct Panel: ViewModifier {
    @Environment(\.palette) private var c
    var radius: CGFloat = 22
    func body(content: Content) -> some View {
        content.background(c.panel, in: .rect(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(c.line, lineWidth: 1).allowsHitTesting(false) }
    }
}
extension View { func panel(_ r: CGFloat = 22) -> some View { modifier(Panel(radius: r)) } }

/// Every button gives the same quick, physical response.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(.rect).scaleEffect(configuration.isPressed ? 0.95 : 1).opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(duration: 0.22), value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, now in now }
    }
}

struct PillButton: View {
    @Environment(\.palette) private var c
    let title: String; var symbol: String?; var filled = false; var tint: Color?; let action: () -> Void
    init(_ title: String, _ symbol: String? = nil, filled: Bool = false, tint: Color? = nil, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.filled = filled; self.tint = tint; self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) { if let symbol { Image(systemName: symbol) }; Text(title).lineLimit(1) }
                .font(.system(size: 16, weight: .semibold)).padding(.horizontal, 17).frame(minHeight: 46)
                .foregroundStyle(filled ? (tint == nil && c.night ? Color(hex: 0x1A1206) : .white) : tint ?? c.ink)
                .background(filled ? AnyShapeStyle(tint ?? c.amber) : AnyShapeStyle(c.raised), in: .capsule)
        }.buttonStyle(Press())
    }
}

/// What a screen shows when it has nothing yet, with the way forward.
struct EmptyNote: View {
    @Environment(\.palette) private var c
    let symbol: String, title: String, detail: String; var action: String?; var run: () -> Void = {}
    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 34, weight: .medium)).foregroundStyle(c.amber)
            Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(c.ink)
            Text(detail).font(.system(size: 15)).foregroundStyle(c.dim).multilineTextAlignment(.center).frame(maxWidth: 380)
            if let action { PillButton(action, filled: true, action: run).padding(.top, 5) }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
