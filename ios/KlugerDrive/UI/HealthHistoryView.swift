import Charts
import SwiftUI

/// How the engine has changed from trip to trip.
struct HealthHistoryView: View {
    @Environment(\.palette) private var c
    let points: [HealthPoint]

    var body: some View {
        let good = Array(points.filter(HealthHistory.isGood).suffix(30))
        VStack(alignment: .leading, spacing: 12) {
            Text("History").font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink)
            if good.count < HealthHistory.needed {
                Text("Trends appear after \(HealthHistory.needed) good trips. You have \(good.count) so far. A good trip is at least 2 km, with the engine warmed up.").font(.system(size: 14)).foregroundStyle(c.dim)
            } else {
                ForEach(HealthHistory.notes(points)) { n in
                    Label { Text(n.text).foregroundStyle(c.ink) } icon: { Image(systemName: symbol(n.tone)).foregroundStyle(n.tone == .worse ? c.warn : n.tone == .better ? c.good : c.dim) }.font(.system(size: 15))
                }
            }
            if good.count >= 2 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 18, alignment: .top)], alignment: .leading, spacing: 18) {
                    TrendChart(title: "Health score", points: good, unit: "", decimals: 0, lines: [.init(name: "Score", color: c.accent, value: { Double($0.score) })], span: 20)
                    TrendChart(title: "Fuel correction", points: good, unit: "%", decimals: 1, lines: [.init(name: "Bank 1", color: c.accent, value: \.trim1), .init(name: "Bank 2", color: Color(hex: c.night ? 0xD9822B : 0xD9730D), value: \.trim2)], zero: true, span: 10)
                    TrendChart(title: "Charging", points: good, unit: " V", decimals: 1, lines: [.init(name: "Volts", color: c.accent, value: \.volts)], span: 1.5)
                }
                Text("Short trips and ones with a cold engine are left out, and so are demo drives. Fuel correction above zero means the computer is adding fuel because the mix is lean.").font(.system(size: 13)).foregroundStyle(c.dim)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func symbol(_ t: HealthHistory.Note.Tone) -> String { switch t { case .worse: "exclamationmark.triangle"; case .better: "checkmark.circle"; case .steady: "equal.circle" } }
}

private struct TrendChart: View {
    struct Line: Identifiable { let name: String, color: Color, value: (TripHealth) -> Double?; var id: String { name } }
    private struct Dot: Identifiable { let id: String, x: Int, y: Double, name: String }
    @Environment(\.palette) private var c
    let title: String, points: [HealthPoint], unit: String, decimals: Int, lines: [Line]
    var zero = false
    /// The least the scale covers, so ordinary wobble doesn't look like a problem.
    var span = 0.0
    @State private var touched: Int?

    var body: some View {
        let dots = lines.flatMap { l in points.enumerated().compactMap { i, p in l.value(p.health).map { Dot(id: "\(l.name)\(i)", x: i, y: $0, name: l.name) } } }
        if !dots.isEmpty {
            let at = min(points.count - 1, max(0, touched ?? points.count - 1))
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.system(size: 14)).foregroundStyle(c.dim)
                    Spacer()
                    Text(points[at].date.formatted(.dateTime.day().month(.abbreviated))).font(.system(size: 13)).foregroundStyle(c.dim)
                }
                HStack(spacing: 12) {
                    ForEach(lines) { l in
                        HStack(spacing: 5) {
                            if lines.count > 1 { Circle().fill(l.color).frame(width: 8, height: 8); Text(l.name).font(.system(size: 13)).foregroundStyle(c.dim) }
                            Text(l.value(points[at].health).map { fmt($0, decimals) + unit } ?? "–").font(.dial(17)).foregroundStyle(c.ink)
                        }
                    }
                }.lineLimit(1)
                Chart {
                    if zero { RuleMark(y: .value("Ideal", 0)).lineStyle(.init(lineWidth: 1)).foregroundStyle(c.dim.opacity(0.5)) }
                    if touched != nil { RuleMark(x: .value("Trip", at)).lineStyle(.init(lineWidth: 1)).foregroundStyle(c.dim.opacity(0.5)) }
                    ForEach(dots) { d in
                        LineMark(x: .value("Trip", d.x), y: .value(title, d.y), series: .value("Line", d.name)).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round)).foregroundStyle(color(d.name))
                        if d.x == at { PointMark(x: .value("Trip", d.x), y: .value(title, d.y)).symbolSize(64).foregroundStyle(color(d.name)) }
                    }
                }
                .chartXSelection(value: $touched)
                .chartXAxis(.hidden)
                .chartXScale(domain: 0...max(1, points.count - 1), range: .plotDimension(padding: 6))
                .chartYScale(domain: scale(dots.map(\.y)))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                        AxisGridLine(stroke: .init(lineWidth: 1)).foregroundStyle(c.line)
                        AxisValueLabel { if let y = v.as(Double.self) { Text(fmt(y, y == y.rounded() ? 0 : 1)).font(.system(size: 12)).foregroundStyle(c.dim) } }
                    }
                }
                .frame(height: 104)
                .accessibilityLabel(title + " by trip")
            }
        }
    }
    private func scale(_ ys: [Double]) -> ClosedRange<Double> {
        let all = zero ? ys + [0] : ys
        guard let lo = all.min(), let hi = all.max() else { return 0...1 }
        let half = max(hi - lo, span) / 2 * 1.1, mid = (lo + hi) / 2
        return (mid - half)...(mid + half)
    }
    private func color(_ n: String) -> Color { lines.first { $0.name == n }?.color ?? c.accent }
}
