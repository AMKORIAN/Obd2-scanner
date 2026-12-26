import SwiftUI

/// The printed face of a dial. Static, so it's drawn once rather than with every reading.
private struct DialFace: View, Equatable {
    let maximum: Double, major: Double, minor: Int, divisor: Double, redline: Double?, night: Bool
    var body: some View {
        let c = Palette(night: night)
        Canvas { g, s in
            let r = min(s.width, s.height) / 2, mid = CGPoint(x: s.width / 2, y: s.height / 2)
            func at(_ v: Double, _ d: Double) -> CGPoint {
                let a = (135 + v / maximum * 270) * .pi / 180
                return CGPoint(x: mid.x + cos(a) * r * d, y: mid.y + sin(a) * r * d)
            }
            let steps = Int(maximum / major) * minor
            for i in 0...steps {
                let v = Double(i) * major / Double(minor), big = i % minor == 0, red = redline.map { v >= $0 } ?? false
                var p = Path(); p.move(to: at(v, 0.97)); p.addLine(to: at(v, big ? 0.86 : 0.91))
                g.stroke(p, with: .color(red ? c.needle : big ? c.ink : c.dim.opacity(0.7)), style: .init(lineWidth: big ? r * 0.022 : r * 0.011, lineCap: .butt))
                if big {
                    g.draw(Text("\(Int(v / divisor))").font(.dial(r * 0.125, .medium)).foregroundStyle(red ? c.needle : c.ink), at: at(v, 0.71))
                }
            }
            if let red = redline {
                var p = Path()
                p.addArc(center: mid, radius: r * 0.985, startAngle: .degrees(135 + red / maximum * 270), endAngle: .degrees(405), clockwise: false)
                g.stroke(p, with: .color(c.needle), lineWidth: r * 0.02)
            }
        }
    }
}

private struct Needle: Shape {
    func path(in b: CGRect) -> Path {
        let m = CGPoint(x: b.midX, y: b.midY), r = b.width / 2, w = r * 0.028
        var p = Path()
        p.move(to: CGPoint(x: m.x + r * 0.54, y: m.y - w)); p.addLine(to: CGPoint(x: m.x + r * 0.93, y: m.y - w * 0.3))
        p.addLine(to: CGPoint(x: m.x + r * 0.93, y: m.y + w * 0.3)); p.addLine(to: CGPoint(x: m.x + r * 0.54, y: m.y + w)); p.closeSubpath()
        return p
    }
}

struct Dial: View {
    @Environment(\.palette) private var c
    let value: Double?, maximum: Double, major: Double; var minor = 5; var divisor = 1.0; var redline: Double?
    let readout: String, unit: String
    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height), f = max(0, min(1, (value ?? 0) / maximum))
            ZStack {
                Circle().fill(RadialGradient(colors: [c.night ? Color(hex: 0x1D2831) : .white, c.night ? Color(hex: 0x0B1015) : Color(hex: 0xE3E8EB)], center: .center, startRadius: 0, endRadius: d / 2))
                Circle().strokeBorder(c.line, lineWidth: 1.5)
                Circle().trim(from: 0, to: 0.75 * f).stroke(AngularGradient(colors: [c.amber.opacity(0), c.amber.opacity(0.55)], center: .center, startAngle: .degrees(0), endAngle: .degrees(max(1, 270 * f))),
                                                            style: .init(lineWidth: d * 0.055)).rotationEffect(.degrees(135)).padding(d * 0.045)
                DialFace(maximum: maximum, major: major, minor: minor, divisor: divisor, redline: redline, night: c.night).equatable()
                Needle().fill(c.needle).shadow(color: c.needle.opacity(c.night ? 0.8 : 0.25), radius: d * 0.018).rotationEffect(.degrees(135 + 270 * f))
                VStack(spacing: 0) {
                    Text(readout).font(.dial(d * 0.155)).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
                    Text(unit).font(.system(size: max(11, d * 0.052), weight: .medium)).foregroundStyle(c.dim)
                }.frame(width: d * 0.48)
            }
            .frame(width: d, height: d).position(x: g.size.width / 2, y: g.size.height / 2)
            .animation(.easeOut(duration: 0.28), value: f)
        }
        .accessibilityElement().accessibilityLabel("\(readout) \(unit)")
    }
}

/// A labelled level bar: coolant, fuel, voltage.
struct LevelBar: View {
    @Environment(\.palette) private var c
    let title: String, symbol: String, text: String, fraction: Double?; var tint: Color?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint ?? c.amber).frame(width: 18)
                Text(title).font(.system(size: 14)).foregroundStyle(c.dim).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 2)
                Text(text).font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(c.ink).fixedSize()
            }
            GeometryReader { g in
                Capsule().fill(c.raised)
                Capsule().fill(tint ?? c.amber).frame(width: max(5, g.size.width * max(0, min(1, fraction ?? 0)))).opacity(fraction == nil ? 0 : 1)
            }.frame(height: 5).animation(.easeOut(duration: 0.3), value: fraction)
        }.accessibilityElement(children: .combine)
    }
}

struct Sparkline: View {
    let values: [Double], color: Color
    var body: some View {
        Canvas { g, s in
            guard values.count > 1, let lo = values.min(), let hi = values.max() else { return }
            let span = max(hi - lo, 0.001)
            var p = Path()
            for (i, v) in values.enumerated() {
                let pt = CGPoint(x: Double(i) / Double(values.count - 1) * s.width, y: s.height - 1.5 - (hi - lo < 0.001 ? 0.5 : (v - lo) / span) * (s.height - 3))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            g.stroke(p, with: .color(color), style: .init(lineWidth: 1.8, lineJoin: .round))
        }
    }
}

struct ScoreRing: View {
    @Environment(\.palette) private var c
    let score: Int?, label: String
    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            ZStack {
                Circle().stroke(c.raised, lineWidth: d * 0.08)
                Circle().trim(from: 0, to: Double(score ?? 0) / 100).stroke(score.map(c.score) ?? c.dim, style: .init(lineWidth: d * 0.08, lineCap: .round)).rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(score.map(String.init) ?? "–").font(.dial(d * 0.27)).foregroundStyle(c.ink)
                    Text(label).font(.system(size: max(11, d * 0.10))).foregroundStyle(c.dim)
                }
            }.padding(d * 0.04).frame(width: d, height: d).position(x: g.size.width / 2, y: g.size.height / 2).animation(.easeOut(duration: 0.6), value: score)
        }
    }
}
