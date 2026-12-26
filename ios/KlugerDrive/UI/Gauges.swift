import SwiftUI

/// A thin arc around a large figure.
struct Dial: View {
    @Environment(\.palette) private var c
    let value: Double?, maximum: Double, major: Double; var divisor = 1.0; var redline: Double?
    let readout: String, unit: String
    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height), f = max(0, min(1, (value ?? 0) / maximum)), w = max(3, d * 0.022)
            let hot = redline.map { (value ?? 0) >= $0 } ?? false
            ZStack {
                Circle().trim(from: 0, to: 0.75).stroke(c.raised, style: .init(lineWidth: w, lineCap: .round)).rotationEffect(.degrees(135)).padding(w)
                if let r = redline {
                    Circle().trim(from: 0.75 * r / maximum, to: 0.75).stroke(c.bad.opacity(0.75), style: .init(lineWidth: w, lineCap: .round)).rotationEffect(.degrees(135)).padding(w)
                }
                Circle().trim(from: 0, to: 0.75 * f)
                    .stroke(AngularGradient(colors: hot ? [c.bad, c.bad] : [c.fill, c.night ? .white : c.fill], center: .center, startAngle: .degrees(0), endAngle: .degrees(max(1, 270 * f))),
                            style: .init(lineWidth: w * 1.7, lineCap: .round))
                    .rotationEffect(.degrees(135)).padding(w).opacity(value == nil || f == 0 ? 0 : 1)
                ForEach(0...Int(maximum / major), id: \.self) { i in
                    let a = (135 + Double(i) * major / maximum * 270) * .pi / 180
                    Text("\(Int(Double(i) * major / divisor))").font(.system(size: max(11, d * 0.055))).monospacedDigit().foregroundStyle(c.dim)
                        .offset(x: cos(a) * d * 0.40, y: sin(a) * d * 0.40)
                }
                VStack(spacing: d * 0.01) {
                    Text(readout).font(.dial(d * 0.25)).foregroundStyle(hot ? c.bad : c.ink).lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
                    Text(unit).font(.system(size: max(12, d * 0.062))).foregroundStyle(c.dim)
                }.frame(width: d * 0.58)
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
                Image(systemName: symbol).font(.system(size: 14, weight: .light)).foregroundStyle(tint ?? c.ink).frame(width: 18)
                Text(title).font(.system(size: 14)).foregroundStyle(c.dim).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 2)
                Text(text).font(.system(size: 15, weight: .medium)).monospacedDigit().foregroundStyle(c.ink).fixedSize()
            }
            GeometryReader { g in
                Capsule().fill(c.raised)
                Capsule().fill(tint ?? c.ink).frame(width: max(5, g.size.width * max(0, min(1, fraction ?? 0)))).opacity(fraction == nil ? 0 : 1)
            }.frame(height: 3).animation(.easeOut(duration: 0.3), value: fraction)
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
                Circle().stroke(c.raised, lineWidth: d * 0.035)
                Circle().trim(from: 0, to: Double(score ?? 0) / 100).stroke(score.map(c.score) ?? c.dim, style: .init(lineWidth: d * 0.035, lineCap: .round)).rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(score.map(String.init) ?? "–").font(.dial(d * 0.32)).foregroundStyle(c.ink)
                    Text(label).font(.system(size: max(11, d * 0.10))).foregroundStyle(c.dim)
                }
            }.padding(d * 0.04).frame(width: d, height: d).position(x: g.size.width / 2, y: g.size.height / 2).animation(.easeOut(duration: 0.6), value: score)
        }
    }
}
