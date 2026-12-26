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
    case harshAccel, harshBrake, overRev, coldRev, coldLoad, speeding, longIdle, fullThrottle, jerky, lugging

    var label: String {
        switch self {
        case .harshAccel: "Harsh acceleration"
        case .harshBrake: "Harsh braking"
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
        case .harshAccel: 4
        case .harshBrake, .coldRev, .speeding: 5
        case .overRev, .coldLoad, .longIdle: 3
        case .fullThrottle, .lugging: 2
        case .jerky: 1
        }
    }
    var cooldown: Double {
        switch self {
        case .harshAccel, .harshBrake: 6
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

    var score: Int {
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
        var g: [String] = []
        if none(.harshBrake) { g.append("Smooth, well-anticipated braking") }
        if none(.harshAccel, .fullThrottle) { g.append("Progressive acceleration") }
        if none(.speeding) { g.append("Kept to your speed limit") }
        if none(.coldRev, .coldLoad) { g.append("Gentle while the engine warmed up") }
        if none(.overRev) { g.append("Stayed out of the high-rev zone") }
        return g
    }
}

struct DriveAnalyzer {
    enum Output { case event(DriveEventType), zeroTo100(Double) }
    var trip = TripSummary()
    var speedLimit = 110.0
    private var speeds: [(t: Double, v: Double)] = [], throttles: [(t: Double, v: Double)] = []
    private var last: [DriveEventType: Double] = [:]
    private var lastT = 0.0, started = false
    private var overRevSince: Double?, speedingSince: Double?, luggingSince: Double?, idleSince: Double?
    private var idleFlagged = false
    private var launch: Double?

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
        if held(speed > speedLimit, &speedingSince, 8) { fire(.speeding, t, &out) }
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
}
