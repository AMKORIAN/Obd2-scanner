import Foundation

/// The 2006 Kluger: 3MZ-FE 3.3 L V6, 72 L tank.
enum Kluger {
    static let displacement = 3.3, tankLitres = 72.0, redline = 6200.0
    private static let afr = 14.7, fuelDensity = 745.0

    /// Air mass flow in g/s: the MAF if present, otherwise a speed-density estimate.
    static func airFlow(_ v: Readings) -> Double? {
        if let m = v["maf"] { return m }
        guard let map = v["map"], let rpm = v["rpm"] else { return nil }
        let t = (v["iat"] ?? 25) + 273.15
        return (map * 1000 / (287.05 * t)) * (displacement / 1000) * 0.85 * (rpm / 120) * 1000
    }

    static func litresPerHour(_ v: Readings) -> Double? {
        if let f = v["fuelRate"] { return f }
        // On the overrun the injectors are off although air still flows.
        if v.texts["fuelsys"]?.contains("decel") == true, (v["speed"] ?? 0) > 10, (v["load"] ?? 0) < 30 { return 0 }
        guard let a = airFlow(v) else { return nil }
        return a * 3600 / (afr * (v["lambdaCmd"] ?? 1) * fuelDensity)
    }
}

enum DriveEventType: String, Codable, CaseIterable {
    case harshAccel, harshBrake, harshCorner, overRev, coldRev, coldLoad, speeding, longIdle, fullThrottle, jerky, lugging

    var label: String {
        switch self {
        case .harshAccel: "Harsh acceleration"
        case .harshBrake: "Harsh braking"
        case .harshCorner: "Fast cornering"
        case .overRev: "High revs (over 4,500)"
        case .coldRev: "Revving a cold engine"
        case .coldLoad: "Heavy throttle while cold"
        case .speeding: "Over your speed limit"
        case .longIdle: "Long idling (over 3 min)"
        case .fullThrottle: "Flooring it"
        case .jerky: "Jerky throttle"
        case .lugging: "Labouring the engine"
        }
    }
    var symbol: String {
        switch self {
        case .harshAccel: "hare.fill"
        case .harshBrake: "exclamationmark.octagon.fill"
        case .harshCorner: "arrow.triangle.turn.up.right.diamond.fill"
        case .overRev: "gauge.with.dots.needle.100percent"
        case .coldRev, .coldLoad: "snowflake"
        case .speeding: "speedometer"
        case .longIdle: "hourglass"
        case .fullThrottle: "flame.fill"
        case .jerky: "waveform.path"
        case .lugging: "tortoise.fill"
        }
    }
    var penalty: Double {
        switch self {
        case .harshAccel, .harshCorner: 4
        case .harshBrake, .coldRev, .speeding: 5
        case .overRev, .coldLoad, .longIdle: 3
        case .fullThrottle, .lugging: 2
        case .jerky: 1
        }
    }
    var cooldown: Double {
        switch self {
        case .harshAccel, .harshBrake, .harshCorner: 6
        case .overRev, .lugging: 15
        case .coldRev, .coldLoad: 30
        case .speeding: 60
        case .longIdle: 0
        case .fullThrottle: 10
        case .jerky: 8
        }
    }
    var tip: String {
        switch self {
        case .harshAccel: "Build speed progressively. Hard launches burn extra fuel and wear the engine mounts, CV joints and tyres."
        case .harshBrake: "Look further ahead and lift off earlier. Hard braking wears pads and rotors fast."
        case .harshCorner: "Brake before the bend, not in it. An SUV this tall leans a lot, and the tyres and passengers feel it."
        case .overRev: "The V6 makes plenty of torque from 3,000 to 4,000 rpm, so there's little to gain above that."
        case .coldRev: "Stay under 3,000 rpm until the coolant passes 60 °C. Cold oil protects the engine poorly."
        case .coldLoad: "Drive gently for the first few kilometres. No need to idle to warm up."
        case .speeding: "Above 100 km/h, drag climbs steeply. Easing back saves real fuel on an SUV this shape."
        case .longIdle: "This V6 uses about 1.5–2 L an hour at idle. Switch off if you'll wait more than a minute or two."
        case .fullThrottle: "At full throttle the engine runs rich to protect itself, which is thirsty. Save it for when you need it."
        case .jerky: "Smooth pedal inputs stop the gearbox hunting and make a nicer ride for passengers."
        case .lugging: "Heavy load at very low revs stresses the bearings. Ease off on hills and let the gearbox shift down."
        }
    }
}

func letterGrade(_ s: Int) -> String { s >= 93 ? "A+" : s >= 85 ? "A" : s >= 77 ? "B" : s >= 68 ? "C" : s >= 55 ? "D" : "F" }

struct TripSummary: Codable, Hashable {
    var start = Date(), end = Date()
    var km = 0.0, litres = 0.0, movingSeconds = 0.0, idleSeconds = 0.0, ecoSeconds = 0.0
    var maxSpeed = 0.0, maxRPM = 0.0, best0to100: Double?
    var counts: [String: Int] = [:]
    /// How it was driven, in detail. Missing on trips from before this was measured, which keep the score they had.
    var quality: DriveQuality?

    var score: Int { quality?.overall ?? countedScore }
    private var countedScore: Int {
        var penalty = 0.0
        for (k, n) in counts { penalty += (DriveEventType(rawValue: k)?.penalty ?? 0) * Double(n) }
        var s = 100 - penalty / max(1, km / 8).squareRoot()
        if movingSeconds > 120, ecoSeconds / movingSeconds > 0.8 { s += 2 }
        return Int(max(0, min(100, s)).rounded())
    }
    var grade: String { letterGrade(score) }
    var economy: Double? { km > 0.3 ? litres / km * 100 : nil }
    var averageSpeed: Double { movingSeconds > 0 ? km / movingSeconds * 3600 : 0 }
    var duration: TimeInterval { end.timeIntervalSince(start) }
    var issues: [(type: DriveEventType, count: Int)] {
        counts.compactMap { k, n in DriveEventType(rawValue: k).map { ($0, n) } }
            .sorted { $0.0.penalty * Double($0.1) > $1.0.penalty * Double($1.1) }
    }
    var praise: [String] {
        guard km > 1 else { return [] }
        func none(_ t: DriveEventType...) -> Bool { t.allSatisfy { counts[$0.rawValue] == nil } }
        // Where a part was measured, it decides. Otherwise the praise could contradict the score beside it.
        func well(_ p: DriveQuality.Part) -> Bool { (quality?.overall == nil ? nil : quality?.score(p)).map { $0 >= 85 } ?? true }
        var g: [String] = []
        if let q = quality, let b = q.best { g.append("Best at \(b.rawValue.lowercased())") }
        if none(.harshBrake), well(.braking) { g.append("Smooth, well-anticipated braking") }
        if none(.harshAccel, .fullThrottle), well(.acceleration) { g.append("Progressive acceleration") }
        if none(.speeding), well(.speed) { g.append("Kept to your speed limit") }
        if none(.coldRev, .coldLoad) { g.append("Gentle while the engine warmed up") }
        if none(.overRev) { g.append("Stayed out of the high-rev zone") }
        return g
    }
}

struct DriveAnalyzer {
    enum Output { case event(DriveEventType), zeroTo100(Double) }
    var trip = TripSummary()
    /// The driver's own, and the signposted one when that's known. Three km/h over the sign is within what the two can differ by.
    var speedLimit = 110.0, posted: Double?
    private var top: Double { posted.map { min($0 + 3, speedLimit) } ?? speedLimit }
    private var speeds: [(t: Double, v: Double)] = [], throttles: [(t: Double, v: Double)] = []
    private var last: [DriveEventType: Double] = [:]
    private var lastT = 0.0, started = false
    private var overRevSince: Double?, speedingSince: Double?, luggingSince: Double?, idleSince: Double?
    private var idleFlagged = false
    private var launch: Double?
    private var quality = DriveQuality(), lastSpeed: Double?, pace: (t: Double, v: Double, a: Double?)?
    private var headings: [(t: Double, course: Double)] = [], wide = 0

    private mutating func fire(_ e: DriveEventType, _ t: Double, _ out: inout [Output]) {
        if let l = last[e], e.cooldown > 0, t - l < e.cooldown { return }
        last[e] = t
        trip.counts[e.rawValue, default: 0] += 1
        out.append(.event(e))
    }

    /// `t` is in seconds.
    mutating func ingest(_ v: Readings, at t: Double) -> [Output] {
        guard let speed = v["speed"], let rpm = v["rpm"] else { return [] }
        var out: [Output] = []
        let dt = lastT > 0 ? min(5, t - lastT) : 0
        lastT = t
        guard rpm >= 300 else { idleSince = nil; return [] }
        // The trip starts with the engine, not when the adapter linked.
        if !started { started = true; trip.start = Date(timeIntervalSince1970: t) }
        trip.end = Date(timeIntervalSince1970: t)
        let load = v["load"] ?? 0

        trip.km += speed * dt / 3600
        if let l = Kluger.litresPerHour(v) { trip.litres += l * dt / 3600 }
        trip.maxSpeed = max(trip.maxSpeed, speed); trip.maxRPM = max(trip.maxRPM, rpm)
        if speed > 2 {
            trip.movingSeconds += dt
            if rpm < 2500 && load < 70 { trip.ecoSeconds += dt }
        } else { trip.idleSeconds += dt }

        measure(v, speed: speed, rpm: rpm, load: load, t: t, dt: dt)
        defer { trip.quality = quality }

        speeds.append((t, speed)); if speeds.count > 60 { speeds.removeFirst() }
        if let ref = speeds.last(where: { t - $0.t >= 1 && t - $0.t <= 2.5 }) {
            let a = (speed - ref.v) / 3.6 / (t - ref.t)
            if a > 3.0 { fire(.harshAccel, t, &out) }
            if a < -3.5 { fire(.harshBrake, t, &out) }
        }
        if let pedal = v["pedalD"] ?? v["throttle"] {
            throttles.append((t, pedal)); if throttles.count > 30 { throttles.removeFirst() }
            if let ref = throttles.last(where: { t - $0.t >= 0.4 && t - $0.t <= 1.2 }), abs(pedal - ref.v) > 35 { fire(.jerky, t, &out) }
        }
        if let c = v["coolant"], c < 60 {
            if rpm > 3000 { fire(.coldRev, t, &out) }
            if load > 75 && speed > 5 { fire(.coldLoad, t, &out) }
        }
        func held(_ on: Bool, _ since: inout Double?, _ secs: Double) -> Bool {
            guard on else { since = nil; return false }
            if since == nil { since = t }
            return t - since! > secs
        }
        if held(rpm > 4500, &overRevSince, 1.5) { fire(.overRev, t, &out) }
        if held(speed > top, &speedingSince, 8) { fire(.speeding, t, &out) }
        if held(rpm < 1300 && load > 80 && speed > 15, &luggingSince, 2) { fire(.lugging, t, &out) }
        if load > 90 && rpm > 2500 { fire(.fullThrottle, t, &out) }
        if held(speed < 1, &idleSince, 180) {
            if !idleFlagged { idleFlagged = true; fire(.longIdle, t, &out) }
        } else if speed >= 1 { idleFlagged = false }

        if speed < 1 { launch = t } else if let l = launch, speed >= 100 {
            let s = t - l
            if s > 3 && s < 40 { trip.best0to100 = min(trip.best0to100 ?? s, s); out.append(.zeroTo100(s)) }
            launch = nil
        }
        return out
    }

    /// Everything that isn't a single event: how hard, how long and how often.
    private mutating func measure(_ v: Readings, speed: Double, rpm: Double, load: Double, t: Double, dt: Double) {
        defer { lastSpeed = speed }
        quality.limit = speedLimit
        if let before = lastSpeed, dt > 0, dt <= 3, let ref = speeds.last(where: { t - $0.t >= 0.9 && t - $0.t <= 3 }) { quality.pace((speed - ref.v) / 3.6 / (t - ref.t), change: speed - before) }
        if speed < 1, let s = idleSince, t - s > 180 { quality.longIdle += dt }
        guard speed > 2 else { pace = nil; return }
        quality.moving += dt
        if rpm < 2500 && load < 70 { quality.easy += dt }
        if posted != nil { quality.signed = (quality.signed ?? 0) + dt }
        if speed > top { quality.over += dt; quality.overWeighted += dt * min(2, max(0.3, (speed - top) / 10)) }
        let cold = (v["coolant"] ?? 90) < 60
        if rpm > 4500 || (cold && (rpm > 3000 || load > 75)) || (rpm < 1300 && load > 80 && speed > 15) { quality.strain += dt }

        // Smoothness comes from the change in acceleration. This car's readings are too far apart to follow the pedal itself.
        guard speed > 10, let p = pace, t - p.t <= 3.5 else { pace = (t, speed, nil); return }
        guard t - p.t >= 1.5 else { return }
        let a = (speed - p.v) / 3.6 / (t - p.t)
        if let b = p.a { quality.jolt(abs(a - b) / (t - p.t), t - p.t) }
        pace = (t, speed, a)
    }

    /// Cornering comes from the iPhone's GPS, because the engine can't feel it. `course` in degrees and `speed` in m/s.
    mutating func bend(course: Double, speed: Double, at t: Double) -> [Output] {
        guard started, speed > 4 else { headings = []; wide = 0; return [] }
        if let l = headings.last, t - l.t > 2.5 || t <= l.t { headings = [] }
        headings.append((t, course)); if headings.count > 3 { headings.removeFirst() }
        // Over two steps, so a single jumpy position doesn't look like a sharp bend.
        guard headings.count == 3, let a = headings.first, t - a.t > 0.8 else { return [] }
        let d = abs(course - a.course).truncatingRemainder(dividingBy: 360), angle = min(d, 360 - d) * .pi / 180
        let side = speed * angle / (t - a.t)
        guard side < 9 else { return [] }   // More than the tyres can hold, so the position was wrong.
        quality.corner(side, t - headings[1].t)
        trip.quality = quality
        wide = side > 4.2 ? wide + 1 : 0
        var out: [Output] = []
        if wide >= 2 { fire(.harshCorner, t, &out) }
        return out
    }
}
