import Foundation

/// One line of a recording's log. Only what was new at that moment is filled in.
struct RecordLine: Codable {
    var t: Double
    /// Readings the car gave in this round, and only those. Nothing is repeated from earlier.
    var n: [String: Double]?, s: [String: String]?
    var la: Double?, lo: Double?
    var codes: FaultState?, health: HealthReport?, sum: TripSummary?, car: CarDetails?
    var event: String?
    init(_ t: Double) { self.t = t }
}

struct CarDetails: Codable, Hashable {
    var vin: String?, link: String?, adapter: String?
    var demo = false
    /// Made from a trip saved before full recording existed: speed, revs and coolant only.
    var partial: Bool?
}

/// One session with the car, from connecting to switching off. This is the part shown in lists and on the Kluger screen;
/// the full log stays in its own file.
struct Recording: Codable, Identifiable, Hashable {
    struct Stat: Codable, Hashable { var min: Double, max: Double, sum: Double, count: Int, last: Double, at: Double; var average: Double { sum / Double(Swift.max(1, count)) } }
    static let traceLength = 60

    var id: UUID, start: Date, end: Date, car: CarDetails
    var rows = 0, engineSeconds = 0.0
    var stats: [String: Stat] = [:], texts: [String: String] = [:]
    /// A rough shape of each reading over the session, for the small charts.
    var trace: [String: [Double]] = [:]
    var faults = FaultState(), health: HealthReport?, trip: TripSummary?
    /// Every code seen, even if it was cleared before the end.
    var seen: [String] = []
    var events: [Event] = []
    var bytes = 0
    struct Event: Codable, Hashable { var t: Double, text: String }

    var km: Double { trip?.km ?? 0 }
    var duration: TimeInterval { end.timeIntervalSince(start) }
    var partial: Bool { car.partial == true }
    var title: String { km > 0.2 ? String(format: "%.1f km drive", km) : engineSeconds > 10 ? "Engine running, parked" : "Ignition on, engine off" }

    /// Boils a log down. Nil if there's too little in it to be of use.
    static func index(_ lines: [RecordLine], id: UUID, bytes: Int = 0) -> Recording? {
        guard let first = lines.first, let last = lines.last else { return nil }
        var r = Recording(id: id, start: Date(timeIntervalSince1970: first.t), end: Date(timeIntervalSince1970: last.t), car: CarDetails(), bytes: bytes)
        var all: [String: [Double]] = [:], lastRow: Double?
        for l in lines {
            if let c = l.car { r.car = c }
            if let c = l.codes { r.faults = c; for x in c.stored + c.pending + c.permanent where !r.seen.contains(x) { r.seen.append(x) } }
            if let h = l.health { r.health = h }
            if let s = l.sum { r.trip = s }
            if let e = l.event { r.events.append(Event(t: l.t, text: e)) }
            for (k, v) in l.s ?? [:] { r.texts[k] = v }
            guard let n = l.n, !n.isEmpty else { continue }
            r.rows += 1
            if (n["rpm"] ?? 0) > 300, let p = lastRow { r.engineSeconds += min(5, max(0, l.t - p)) }
            lastRow = l.t
            for (k, v) in n {
                all[k, default: []].append(v)
                if var s = r.stats[k] { s.min = min(s.min, v); s.max = max(s.max, v); s.sum += v; s.count += 1; s.last = v; s.at = l.t; r.stats[k] = s }
                else { r.stats[k] = Stat(min: v, max: v, sum: v, count: 1, last: v, at: l.t) }
            }
        }
        for (k, v) in all { r.trace[k] = v.count <= traceLength ? v : (0..<traceLength).map { v[$0 * (v.count - 1) / (traceLength - 1)] } }
        // A glance at the car as the ignition goes off isn't a session.
        guard r.engineSeconds >= 10 || !r.seen.isEmpty || (r.rows > 0 && r.duration >= 60) else { return nil }
        return r
    }
}

/// The log file: one JSON object a line, so a crash can only ever cost the last line.
enum RecordLog {
    static func encode(_ lines: [RecordLine]) -> Data {
        let e = JSONEncoder()
        var out = Data()
        for l in lines { if let d = try? e.encode(l) { out.append(d); out.append(10) } }
        return out
    }
    static func decode(_ d: Data) -> [RecordLine] {
        let j = JSONDecoder()
        return d.split(separator: 10).compactMap { try? j.decode(RecordLine.self, from: Data($0)) }
    }
}
