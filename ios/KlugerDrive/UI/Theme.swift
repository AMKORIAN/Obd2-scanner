import SwiftUI

/// "1:04", without a leading zero or am/pm, in the phone's 12- or 24-hour style.
func clockText(_ d: Date) -> String {
    let s = d.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
    return s.hasPrefix("0") && !s.hasPrefix("00") ? String(s.dropFirst()) : s
}

extension Color {
    init(hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}

/// Black, white and one blue. Colour is kept for the route, the main button and things that need attention.
struct Palette {
    let night: Bool
    var ground: Color { Color(hex: night ? 0x000000 : 0xF1F1F3) }
    var ink: Color { Color(hex: night ? 0xF4F5F6 : 0x171A20) }
    var dim: Color { Color(hex: night ? 0x979CA3 : 0x5C5E62) }
    var panel: Color { Color(hex: night ? 0x141517 : 0xFFFFFF) }
    var raised: Color { Color(hex: night ? 0x25272B : 0xE9EAED) }
    var line: Color { night ? Color.white.opacity(0.08) : Color.black.opacity(0.07) }
    /// The one accent. `fill` sits behind white text, `accent` is for lines and symbols.
    var fill: Color { Color(hex: 0x3E6AE1) }
    var accent: Color { Color(hex: night ? 0x6E94FF : 0x3457C4) }
    var good: Color { Color(hex: night ? 0x4CD08A : 0x147A4B) }
    var warn: Color { Color(hex: night ? 0xF2B04A : 0x9A5B00) }
    var bad: Color { Color(hex: night ? 0xFF6B60 : 0xC4291C) }
    var route: Color { Color(hex: 0x3E7BFA) }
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
    /// Figures. The bigger they are, the lighter they're drawn.
    static func dial(_ size: CGFloat, _ weight: Font.Weight? = nil) -> Font {
        .system(size: size, weight: weight ?? (size >= 40 ? .light : size >= 26 ? .regular : .medium)).monospacedDigit()
    }
}

/// Colours the drawn Kluger comes in.
enum Paint: String, Codable, CaseIterable, Identifiable {
    case silver, white, graphite, blue, red, gold
    var id: String { rawValue }
    var name: String { switch self { case .silver: "Silver"; case .white: "White"; case .graphite: "Graphite"; case .blue: "Blue"; case .red: "Red"; case .gold: "Gold" } }
    var swatch: [UInt32] {
        switch self { case .silver: [0xE9ECEF, 0x7E858C]; case .white: [0xFFFFFF, 0xC9CED3]; case .graphite: [0x6B7178, 0x1D2023]; case .blue: [0x5F8AC0, 0x17315A]; case .red: [0xC9443F, 0x5C0D12]; case .gold: [0xE6D8BE, 0x8A7A5C] }
    }
}

struct Panel: ViewModifier {
    @Environment(\.palette) private var c
    var radius: CGFloat
    func body(content: Content) -> some View { content.background(c.panel).clipShape(.rect(cornerRadius: radius, style: .continuous)) }
}
extension View { func panel(_ r: CGFloat = 18) -> some View { modifier(Panel(radius: r)) } }

/// Every button gives the same quick, physical response.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(.rect).scaleEffect(configuration.isPressed ? 0.96 : 1).opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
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
        Button(action: action) { ButtonFace(title: title, symbol: symbol, filled: filled, tint: tint) }.buttonStyle(Press())
    }
}

/// The look of a button, also used by share links.
struct ButtonFace: View {
    @Environment(\.palette) private var c
    let title: String; var symbol: String?; var filled = false; var tint: Color?; var wide = false
    var body: some View {
        HStack(spacing: 8) { if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .medium)) }; Text(title).lineLimit(1) }
            .font(.system(size: 16, weight: .medium)).padding(.horizontal, filled ? 24 : 16).frame(maxWidth: wide ? .infinity : nil, minHeight: 46)
            .foregroundStyle(filled ? .white : tint ?? c.ink)
            .background(filled ? tint ?? c.fill : c.raised, in: .rect(cornerRadius: 10, style: .continuous))
    }
}

/// A round control with a thin symbol, for the row under the car.
struct RoundButton: View {
    @Environment(\.palette) private var c
    let symbol: String, label: String; var badge: Color?; var caption = false; let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 20, weight: .light)).foregroundStyle(c.ink).frame(width: 50, height: 50)
                    .background(c.raised, in: .circle)
                    .overlay(alignment: .topTrailing) { if let badge { Circle().fill(badge).frame(width: 11, height: 11).overlay { Circle().stroke(c.ground, lineWidth: 2) } } }
                if caption { Text(label).font(.system(size: 13)).foregroundStyle(c.dim).lineLimit(1) }
            }
        }.buttonStyle(Press()).accessibilityLabel(label)
    }
}

/// What a screen shows when it has nothing yet, with the way forward.
struct EmptyNote: View {
    @Environment(\.palette) private var c
    let symbol: String, title: String, detail: String; var action: String?; var run: () -> Void = {}
    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 36, weight: .thin)).foregroundStyle(c.ink).padding(.bottom, 4)
            Text(title).font(.system(size: 21, weight: .medium)).foregroundStyle(c.ink)
            Text(detail).font(.system(size: 15)).foregroundStyle(c.dim).multilineTextAlignment(.center).frame(maxWidth: 380)
            if let action { PillButton(action, filled: true, action: run).padding(.top, 8) }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
