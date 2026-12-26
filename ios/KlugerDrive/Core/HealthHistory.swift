import Foundation

/// How the engine looked over one trip, kept with the trip. Averages cover that trip alone.
struct TripHealth: Codable, Hashable {
    var score: Int, systems: [String: Int], confidence: Double
    /// Average fuel correction in percent. Above zero the bank runs lean.
    var trim1: Double?, trim2: Double?
    /// Average volts with the engine running.
    var volts: Double?
    /// Nil when the codes weren't read on that trip.
    var stored: [String]?, pending: [String]?
}

struct HealthPoint: Identifiable, Hashable { let id: UUID, date: Date, km: Double, health: TripHealth }

/// Finds changes over many trips. It stays quiet unless the change is clear and big enough to matter.
enum HealthHistory {
    static let needed = 5, window = 8

    struct Trend: Equatable { let from: Double, to: Double, count: Int; var change: Double { to - from } }
    struct Note: Identifiable, Equatable {
        enum Tone { case worse, better, steady }
        let text: String, tone: Tone
        var id: String { text }
    }

    /// Long enough to warm up and with most of the engine checks filled in.
    static func isGood(_ p: HealthPoint) -> Bool { p.km >= 2 && p.health.confidence >= 0.6 }

    /// A straight line through the values, oldest first. Nil if they're too few, too scattered or barely move.
    static func trend(_ values: [Double], least: Double) -> Trend? {
        let v = Array(values.suffix(window)), n = Double(v.count)
        guard v.count >= needed else { return nil }
        let mx = (n - 1) / 2, my = v.reduce(0, +) / n
        var xy = 0.0, xx = 0.0, yy = 0.0
        for (i, y) in v.enumerated() { let dx = Double(i) - mx, dy = y - my; xy += dx * dy; xx += dx * dx; yy += dy * dy }
        guard yy > 0 else { return nil }
        let slope = xy / xx, fit = xy * xy / (xx * yy)
        let t = Trend(from: my - slope * mx, to: my + slope * mx, count: v.count)
        return fit >= 0.5 && abs(t.change) >= least ? t : nil
    }

    static func notes(_ all: [HealthPoint]) -> [Note] {
        let good = all.filter(isGood).sorted { $0.date < $1.date }
        guard good.count >= needed else { return [] }
        let recent = Array(good.suffix(window))
        var out: [Note] = []
        func percent(_ v: Double) -> String { let r = v.rounded(); return (r > 0 ? "+" : "") + String(format: "%.0f", r == 0 ? 0 : r) + "%" }

        for (bank, key) in [(1, \TripHealth.trim1), (2, \TripHealth.trim2)] {
            guard let t = trend(recent.compactMap { $0.health[keyPath: key] }, least: 3) else { continue }
            let range = " (from about \(percent(t.from)) to \(percent(t.to)))"
            if abs(t.to) < abs(t.from) { out.append(Note(text: "Bank \(bank)'s fuel mix has been moving back towards normal over your last \(t.count) trips\(range).", tone: .better)) }
            else { out.append(Note(text: "Bank \(bank) has been getting \(t.change > 0 ? "leaner" : "richer") over your last \(t.count) trips\(range).", tone: .worse)) }
        }
        if let t = trend(recent.compactMap(\.health.volts), least: 0.25) {
            let range = String(format: " (from about %.1f to %.1f volts)", t.from, t.to)
            if t.change < 0 { out.append(Note(text: "Charging voltage has been dropping over your last \(t.count) trips\(range).", tone: t.to < 13.5 ? .worse : .steady)) }
            else { out.append(Note(text: "Charging voltage has been rising over your last \(t.count) trips\(range).", tone: t.to > 14.8 ? .worse : t.from < 13.5 ? .better : .steady)) }
        }
        if let t = trend(recent.map { Double($0.health.score) }, least: 8) {
            out.append(Note(text: "The health score has gone \(t.change < 0 ? "down" : "up") over your last \(t.count) trips (from about \(Int(t.from.rounded())) to \(Int(t.to.rounded()))).", tone: t.change < 0 ? .worse : .better))
        }
        let read = recent.filter { $0.health.stored != nil }
        var seen: [String: Int] = [:]
        for p in read { for c in Set((p.health.stored ?? []) + (p.health.pending ?? [])) { seen[c, default: 0] += 1 } }
        for (c, n) in seen.sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }).prefix(3) where n >= 2 {
            out.append(Note(text: "\(c) was there on \(n) of your last \(read.count) trips.", tone: .worse))
        }
        if out.isEmpty { out.append(Note(text: "Nothing has changed much over your last \(recent.count) trips.", tone: .steady)) }
        return out
    }
}
