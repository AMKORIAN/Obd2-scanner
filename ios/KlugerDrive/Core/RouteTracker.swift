import CoreLocation

/// Follows progress along a route line. Pure geometry, so it can be tested without a phone.
struct RouteTracker {
    struct Fix { let along: Double, offset: Double, coordinate: CLLocationCoordinate2D, bearing: Double }
    let points: [CLLocationCoordinate2D]
    let distances: [Double]
    private var cursor = 0
    var total: Double { distances.last ?? 0 }

    init(points: [CLLocationCoordinate2D]) {
        self.points = points
        var d = [0.0]
        for i in points.indices.dropFirst() { d.append(d[i - 1] + Self.metres(points[i - 1], points[i])) }
        distances = points.isEmpty ? [] : d
    }

    static func metres(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let k = cos((a.latitude + b.latitude) / 2 * .pi / 180)
        return hypot((b.latitude - a.latitude) * 111_320, (b.longitude - a.longitude) * 111_320 * k)
    }
    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let k = cos(a.latitude * .pi / 180)
        let d = atan2((b.longitude - a.longitude) * k, b.latitude - a.latitude) * 180 / .pi
        return d < 0 ? d + 360 : d
    }

    private func project(_ c: CLLocationCoordinate2D, _ range: Range<Int>) -> (i: Int, fix: Fix)? {
        var best: (Int, Fix)?
        let k = cos(c.latitude * .pi / 180)
        for i in range {
            let a = points[i], b = points[i + 1]
            let bx = (b.longitude - a.longitude) * k, by = b.latitude - a.latitude
            let px = (c.longitude - a.longitude) * k, py = c.latitude - a.latitude
            let len = bx * bx + by * by
            let f = len > 0 ? max(0, min(1, (px * bx + py * by) / len)) : 0
            let off = hypot(px - f * bx, py - f * by) * 111_320
            if best == nil || off < best!.1.offset {
                let p = CLLocationCoordinate2D(latitude: a.latitude + by * f, longitude: a.longitude + (b.longitude - a.longitude) * f)
                best = (i, Fix(along: distances[i] + (distances[i + 1] - distances[i]) * f, offset: off, coordinate: p, bearing: Self.bearing(a, b)))
            }
        }
        return best
    }

    /// Looks just ahead first, so a route that crosses itself doesn't jump; falls back to the whole line.
    mutating func update(_ c: CLLocationCoordinate2D) -> Fix? {
        guard points.count > 1 else { return nil }
        let last = points.count - 1
        var end = cursor
        while end < last, distances[end] < distances[cursor] + 600 { end += 1 }
        let near = project(c, max(0, cursor - 2)..<max(end, min(cursor + 1, last)))
        if let n = near, n.fix.offset < 40 { cursor = n.i; return n.fix }
        guard let any = project(c, 0..<last) else { return nil }
        if any.fix.offset < 40 { cursor = any.i; return any.fix }
        return near.map { $0.fix.offset < any.fix.offset ? $0.fix : any.fix } ?? any.fix
    }

    /// The piece of the line between two distances along it.
    func slice(from a: Double, to b: Double) -> [CLLocationCoordinate2D] {
        let a = max(0, a), b = min(total, b)
        guard b > a, let p = position(at: a), let q = position(at: b) else { return [] }
        return [p.coordinate] + points.indices.filter { distances[$0] > a && distances[$0] < b }.map { points[$0] } + [q.coordinate]
    }
    static func offset(_ c: CLLocationCoordinate2D, metres: Double, bearing: Double) -> CLLocationCoordinate2D {
        let r = bearing * .pi / 180
        return .init(latitude: c.latitude + metres * cos(r) / 111_320, longitude: c.longitude + metres * sin(r) / (111_320 * cos(c.latitude * .pi / 180)))
    }

    func position(at metres: Double) -> (coordinate: CLLocationCoordinate2D, bearing: Double)? {
        guard points.count > 1 else { return nil }
        let i = max(0, min(points.count - 2, (distances.firstIndex { $0 > metres } ?? points.count - 1) - 1))
        let len = distances[i + 1] - distances[i], f = len > 0 ? min(1, (metres - distances[i]) / len) : 0
        let a = points[i], b = points[i + 1]
        return (.init(latitude: a.latitude + (b.latitude - a.latitude) * f, longitude: a.longitude + (b.longitude - a.longitude) * f), Self.bearing(a, b))
    }
}

enum Maneuver {
    static func symbol(_ text: String) -> String {
        // Street names come after "onto", and "Wright St" or "Frampton Ave" must not pick the arrow.
        let full = text.lowercased(), action = full.components(separatedBy: " onto ")[0].replacingOccurrences(of: #" on (?!the |your ).*"#, with: "", options: .regularExpression)
        let words = Set(action.split { !$0.isLetter && $0 != "-" }.map(String.init))
        func has(_ w: String...) -> Bool { !words.isDisjoint(with: w) }
        let left = has("left"), right = has("right")
        if has("destination", "arrive", "arrived") { return "mappin.and.ellipse" }
        if has("u-turn") { return "arrow.uturn.down" }
        if has("roundabout", "rotary") { return left ? "arrow.turn.up.left" : right ? "arrow.turn.up.right" : "arrow.clockwise" }
        if has("merge") { return "arrow.merge" }
        if has("exit", "ramp", "slight", "keep") { return right ? "arrow.up.right" : "arrow.up.left" }
        if left { return "arrow.turn.up.left" }
        if right { return "arrow.turn.up.right" }
        return "arrow.up"
    }
    static func distance(_ m: Double) -> String {
        if m >= 10_000 { return "\(Int((m / 1000).rounded())) km" }
        if m >= 950 { return String(format: "%.1f km", m / 1000) }
        return "\(max(0, Int((m / (m > 200 ? 50 : 10)).rounded()) * (m > 200 ? 50 : 10))) m"
    }
    static func spokenDistance(_ m: Double) -> String {
        if m >= 950 {
            let k = (m / 1000 * 10).rounded() / 10
            return k == 1 ? "1 kilometre" : "\(k == k.rounded() ? "\(Int(k))" : "\(k)") kilometres"
        }
        return "\(Int((m / 50).rounded()) * 50) metres"
    }
    /// Text-to-speech reads "Rd" and "M1" badly.
    static func spoken(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\\bSt\\b(?= [A-Z])", with: "Saint", options: .regularExpression)
        for (a, b) in [("Rd", "Road"), ("St", "Street"), ("Ave", "Avenue"), ("Av", "Avenue"), ("Dr", "Drive"), ("Hwy", "Highway"), ("Fwy", "Freeway"),
                       ("Pde", "Parade"), ("Tce", "Terrace"), ("Cres", "Crescent"), ("Ct", "Court"), ("Pl", "Place"), ("Ln", "Lane"), ("Mwy", "Motorway"), ("Blvd", "Boulevard")] {
            t = t.replacingOccurrences(of: "\\b\(a)\\b", with: b, options: .regularExpression)
        }
        return t
    }
}
