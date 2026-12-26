import SwiftUI

/// A thin arc around a large figure.
struct Dial: View {
    @Environment(\.palette) private var c
    @Environment(\.calm) private var calm
    let value: Double?, maximum: Double, major: Double; var divisor = 1.0; var redline: Double?
    let readout: String, unit: String
    private var fraction: Double { max(0, min(1, (value ?? 0) / maximum)) }
    private var hot: Bool { redline.map { (value ?? 0) >= $0 } ?? false }

    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            ZStack {
                arcs(max(3, d * 0.022))
                numbers(d)
                centre(d)
            }
            .frame(width: d, height: d).position(x: g.size.width / 2, y: g.size.height / 2)
            .animation(calm ? nil : .easeOut(duration: 0.28), value: fraction)
        }
        .accessibilityElement().accessibilityLabel("\(readout) \(unit)")
    }

    private func arc<S: ShapeStyle>(_ from: Double, _ to: Double, _ style: S, _ width: CGFloat) -> some View {
        Circle().trim(from: from * 0.75, to: to * 0.75).stroke(style, style: StrokeStyle(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(135))
    }

    private func arcs(_ w: CGFloat) -> some View {
        let glow: [Color] = hot ? [c.bad, c.bad] : [c.fill, c.night ? Color.white : c.fill]
        let sweep = AngularGradient(colors: glow, center: .center, startAngle: .degrees(0), endAngle: .degrees(max(1, 270 * fraction)))
        return ZStack {
            arc(0, 1, c.raised, w)
            if let r = redline { arc(r / maximum, 1, c.bad.opacity(0.75), w) }
            arc(0, fraction, sweep, w * 1.7).opacity(fraction == 0 ? 0 : 1)
        }.padding(w)
    }

    private func numbers(_ d: CGFloat) -> some View {
        ForEach(0..<(Int(maximum / major) + 1), id: \.self) { i in
            let v = Double(i) * major
            let a: Double = (135 + v / maximum * 270) * .pi / 180
            let r = Double(d) * 0.40
            Text("\(Int(v / divisor))").font(.system(size: max(11, d * 0.055))).monospacedDigit().foregroundStyle(c.dim).offset(x: cos(a) * r, y: sin(a) * r)
        }
    }

    private func centre(_ d: CGFloat) -> some View {
        VStack(spacing: d * 0.01) {
            Text(readout).font(.dial(d * 0.25)).foregroundStyle(hot ? c.bad : c.ink).lineLimit(1).minimumScaleFactor(0.5)
            Text(unit).font(.system(size: max(12, d * 0.062))).foregroundStyle(c.dim)
        }.frame(width: d * 0.58)
    }
}

/// A labelled level bar: coolant, fuel, voltage.
struct LevelBar: View {
    @Environment(\.palette) private var c
    @Environment(\.calm) private var calm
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
            }.frame(height: 3).animation(calm ? nil : .easeOut(duration: 0.3), value: fraction)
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
    @Environment(\.calm) private var calm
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
            }.padding(d * 0.04).frame(width: d, height: d).position(x: g.size.width / 2, y: g.size.height / 2).animation(calm ? nil : .easeOut(duration: 0.6), value: score)
        }
    }
}
