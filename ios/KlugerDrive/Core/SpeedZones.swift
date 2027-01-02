import CoreLocation

/// The speed zones of New South Wales, read a few kilometres at a time from a packed file. See scripts/speedzones.py for its layout.
final class SpeedZones {
    enum Kind: UInt8 { case usual, posted, school, pedestrian, shared, variable }
    struct Line { let kind: Kind, speed: Int, hours: Int, points: [CLLocationCoordinate2D] }
    /// The day Transport for NSW made the file, as 20270101.
    let date: Int
    /// Minutes after midnight: morning from and to, afternoon from and to.
    let hours: [[Int]]
    private let data: Data, keys: [Int32], offsets: [Int], start: Int, length: Int
    private var cache: [Int32: [Line]] = [:]
    private static let cell = 0.05, west = 140.0, south = -38.0

    init?(_ d: Data) {
        let d = d.startIndex == 0 ? d : Data(d)
        func u32(_ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 | Int(d[i + 2]) << 16 | Int(d[i + 3]) << 24 }
        func u16(_ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 }
        guard d.count > 14, d.prefix(4) == Data("KSZ1".utf8) else { return nil }
        let times = u16(8)
        var at = 10
        guard times > 0, d.count >= at + times * 8 + 4 else { return nil }
        date = u32(4)
        hours = (0..<times).map { t in (0..<4).map { u16(10 + t * 8 + $0 * 2) } }
        at += times * 8
        let n = u32(at); at += 4
        guard d.count >= at + n * 8 + 4 else { return nil }
        var k: [Int32] = [], o: [Int] = []
        k.reserveCapacity(n); o.reserveCapacity(n)
        for i in 0..<n { k.append(Int32(truncatingIfNeeded: u32(at + i * 8))); o.append(u32(at + i * 8 + 4)) }
        at += n * 8
        length = u32(at); start = at + 4
        guard d.count >= start + length else { return nil }
        data = d; keys = k; offsets = o
    }

    /// Every line that could pass within a couple of hundred metres.
    func lines(near c: CLLocationCoordinate2D) -> [[Line]] {
        // A line sits in the tile where it starts, and can reach about 1.5 km out of it.
        let m = 0.018
        func span(_ v: Double) -> ClosedRange<Int> { Int(((v - m) / Self.cell).rounded(.down))...Int(((v + m) / Self.cell).rounded(.down)) }
        let want = span(c.longitude - Self.west).flatMap { x in span(c.latitude - Self.south).map { Int32(x * 1000 + $0) } }
        if cache.count > 12 { cache = cache.filter { want.contains($0.key) } }
        return want.map { k in
            if let l = cache[k] { return l }
            let l = read(k); cache[k] = l
            return l
        }
    }

    private func read(_ key: Int32) -> [Line] {
        var lo = 0, hi = keys.count
        while lo < hi { let m = (lo + hi) / 2; if keys[m] < key { lo = m + 1 } else { hi = m } }
        guard lo < keys.count, keys[lo] == key else { return [] }
        let from = start + offsets[lo], to = start + (lo + 1 < offsets.count ? offsets[lo + 1] : length)
        guard from <= to, to <= data.count else { return [] }
        let x0 = Int(((Self.west + Double(key / 1000) * Self.cell) * 1e5).rounded()), y0 = Int(((Self.south + Double(key % 1000) * Self.cell) * 1e5).rounded())
        var out: [Line] = []
        [UInt8](data[from..<to]).withUnsafeBufferPointer { b in
            var i = 0
            func number() -> Int {
                var v = 0, shift = 0
                while i < b.count, shift < 56 { let x = Int(b[i]); i += 1; v |= (x & 127) << shift; shift += 7; if x < 128 { break } }
                return v
            }
            func signed() -> Int { let v = number(); return (v >> 1) ^ -(v & 1) }
            while i < b.count {
                let head = b[i]; i += 1
                let kind = Kind(rawValue: head >> 4) ?? .posted
                var h = 0
                if kind == .school, i < b.count { h = Int(b[i]); i += 1 }
                let n = number()
                guard n > 1, n <= b.count else { return }
                var x = x0, y = y0, p: [CLLocationCoordinate2D] = []
                p.reserveCapacity(n)
                for _ in 0..<n { x += signed(); y += signed(); p.append(.init(latitude: Double(y) / 1e5, longitude: Double(x) / 1e5)) }
                out.append(Line(kind: kind, speed: Int(head & 15) * 10, hours: h, points: p))
            }
        }
        return out
    }
}

/// Which limit applies to the car, from where it is and which way it's going.
struct SpeedLimitFinder {
    struct Limit: Equatable {
        /// The one that applies now.
        var kmh: Int
        /// In a school zone, during its hours.
        var school = false
        /// The signs there can change, so the real limit may be lower.
        var variable = false
    }
    private(set) var limit: Limit?
    private var next: (speed: Int, times: Int)?, missed = 0

    /// `speed` is in m/s. Below walking pace the direction is noise, so the last answer stays.
    mutating func update(_ c: CLLocationCoordinate2D, accuracy: Double, course: Double?, speed: Double, at date: Date, zones: SpeedZones) -> Limit? {
        guard accuracy <= 50, let course, speed > 2 else { return limit }
        let k = cos(c.latitude * .pi / 180), kmh = speed * 3.6
        var best: (cost: Double, line: SpeedZones.Line)?, school: (off: Double, line: SpeedZones.Line)?
        for l in zones.lines(near: c).joined() {
            for i in 1..<l.points.count {
                let a = l.points[i - 1], b = l.points[i]
                // Most lines are nowhere near, so rule them out cheaply.
                if min(a.latitude, b.latitude) - c.latitude > 0.0003 || c.latitude - max(a.latitude, b.latitude) > 0.0003 || min(a.longitude, b.longitude) - c.longitude > 0.0004 || c.longitude - max(a.longitude, b.longitude) > 0.0004 { continue }
                let bx = (b.longitude - a.longitude) * k, by = b.latitude - a.latitude, px = (c.longitude - a.longitude) * k, py = c.latitude - a.latitude
                let len = bx * bx + by * by, f = len > 0 ? max(0, min(1, (px * bx + py * by) / len)) : 0
                let off = hypot(px - f * bx, py - f * by) * 111_320
                guard off < 28 else { continue }
                // The lines don't say which way the traffic goes, so either direction along one will do.
                let t = RouteTracker.turn(course, RouteTracker.bearing(a, b)), angle = min(t, 180 - t)
                guard angle < 28 else { continue }
                if l.kind == .school { if off < school?.off ?? 20 { school = (off, l) }; continue }
                var cost = off + angle * 0.4
                // Staying put is likelier than a change, and a motorway likelier than the lane beside it for a car doing 100.
                if l.speed == limit.map({ $0.school ? base : $0.kmh }) { cost -= 6 }
                // Shared paths run beside the real road, and a changing sign stands for the whole stretch.
                if l.kind == .shared { cost += 12 } else if l.kind == .variable { cost -= 4 }
                cost += max(0, kmh - Double(l.speed) - 10) * 0.3
                if cost < best?.cost ?? .infinity { best = (cost, l) }
            }
        }
        guard let b = best?.line else {
            missed += 1
            if missed >= 5 { limit = nil; next = nil }
            return limit
        }
        missed = 0
        if (limit == nil && !doubted) || b.speed == base { base = b.speed; next = nil }
        else {
            // Passing a side street or going under a bridge can match once, but not three times running.
            let times = next?.speed == b.speed ? (next?.times ?? 0) + 1 : 1
            next = (b.speed, times)
            if times >= (speed > 17 ? 3 : 4) { base = b.speed; next = nil; doubted = false; tooFast = 0 }
        }
        // Some motorways have no posted limit in the data, only the 50 of the streets around them. Traffic well above that gives it away,
        // and then it's better to say nothing than to be wrong.
        if b.kind == .usual || b.kind == .shared, b.speed == base { if kmh > Double(base) + 12 { tooFast += 1 } else if !doubted { tooFast = 0 } } else if b.speed == base { tooFast = 0; doubted = false }
        if tooFast >= 4 { doubted = true }
        if doubted { limit = nil; return nil }
        steady = b.kind == .variable ? 0 : steady + 1
        var now = Limit(kmh: base, variable: steady < 5)
        if let s = school?.line, s.speed < base, SchoolDays.isOn(date, hours: zones.hours.indices.contains(s.hours) ? zones.hours[s.hours] : zones.hours[0]) { now.kmh = s.speed; now.school = true }
        limit = now
        return now
    }
    private var base = 0, tooFast = 0, doubted = false, steady = 5
}

/// When the school zones in NSW are on. From the Department of Education's calendar, including the days only teachers are there,
/// because the zones are on then too.
enum SchoolDays {
    private static let terms: [Int: [(Int, Int)]] = [
        2027: [(128, 409), (427, 702), (719, 924), (1011, 1220)],
        2028: [(131, 407), (424, 707), (724, 929), (1016, 1221)],
        2029: [(129, 413), (430, 706), (723, 928), (1015, 1220)],
    ]
    /// Public holidays that fall in a term.
    private static let holidays: Set<Int> = [20270326, 20270329, 20270614, 20280425, 20280612, 20290330, 20290402, 20290611]
    static let sydney: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Sydney") ?? .current; return c }()

    /// Schools in the far west start first term a week later. The earlier date is used for all, so a zone is never missed.
    static func isOn(_ date: Date, hours h: [Int]) -> Bool {
        let p = sydney.dateComponents([.year, .month, .day, .weekday, .hour, .minute], from: date)
        guard let y = p.year, let m = p.month, let d = p.day, let w = p.weekday, w != 1, w != 7, h.count == 4 else { return false }
        let now = (p.hour ?? 0) * 60 + (p.minute ?? 0), day = m * 100 + d
        guard (h[0]..<h[1]).contains(now) || (h[2]..<h[3]).contains(now), !holidays.contains(y * 10_000 + day) else { return false }
        // Past the last calendar here it's safer to treat every weekday as a school day.
        guard let t = terms[y] else { return true }
        return t.contains { day >= $0.0 && day <= $0.1 }
    }
}
