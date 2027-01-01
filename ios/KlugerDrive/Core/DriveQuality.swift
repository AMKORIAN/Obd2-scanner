import Foundation

/// How well the car was driven, measured all the way through a trip rather than by counting mistakes.
/// Speeding up, slowing down and cornering are judged by how hard they were and how much of the drive they made up,
/// so one firm stop in an hour barely matters and a habit does.
struct DriveQuality: Codable, Hashable {
    enum Part: String, CaseIterable, Identifiable {
        case braking = "Braking", acceleration = "Acceleration", cornering = "Cornering", smoothness = "Smoothness", speed = "Speed", engine = "Engine care", economy = "Economy"
        var id: String { rawValue }
        var weight: Double { switch self { case .braking: 25; case .acceleration, .cornering: 15; case .smoothness: 10; case .speed, .engine: 12; case .economy: 11 } }
        var symbol: String {
            switch self { case .braking: "exclamationmark.octagon"; case .acceleration: "hare"; case .cornering: "arrow.triangle.turn.up.right.diamond"; case .smoothness: "waveform.path"
            case .speed: "speedometer"; case .engine: "engine.combustion"; case .economy: "leaf" }
        }
        var advice: String {
            switch self {
            case .braking: "Look further ahead and lift off sooner, so most stops need only a light press."
            case .acceleration: "Build speed over a few more seconds. It saves petrol and is easier on the tyres and mounts."
            case .cornering: "Slow down before the bend, then hold a steady speed through it."
            case .smoothness: "Hold the pedal steady instead of pressing and lifting. The gearbox will change less too."
            case .speed: "Ease back to your set speed. Above 100 km/h, drag uses a lot more petrol."
            case .engine: "Stay under 3,000 rpm until the engine is warm, and let it change down on hills."
            case .economy: "Use light throttle and early gear changes, and switch off for waits of more than a couple of minutes."
            }
        }
    }

    /// Speed shed and gained in km/h, in all, gently, and weighted by how hard it was.
    var shed = 0.0, shedGently = 0.0, shedHard = 0.0, gained = 0.0, gainedGently = 0.0, gainedHard = 0.0
    /// Hardest moments in m/s².
    var hardestBrake = 0.0, hardestPush = 0.0, hardestCorner = 0.0
    var cornering = 0.0, corneringHard = 0.0
    var moving = 0.0, easy = 0.0, over = 0.0, overWeighted = 0.0, limit = 110.0
    var steadySeconds = 0.0, uneven = 0.0, unevenHard = 0.0, strain = 0.0, longIdle = 0.0
    /// Seconds judged against the signposted limit. Missing on trips from before the app knew it.
    var signed: Double?

    /// 0 up to `from`, 1 at `to`, and more beyond it.
    private static func hardness(_ a: Double, _ from: Double, _ to: Double) -> Double { min(2, max(0, (a - from) / (to - from))) }

    // The adapter gives this car's speed about every two seconds, so these are averages over that time. A stop that peaks
    // at 3 m/s² shows as about 2, which is why "hard" starts lower here than in tests done with faster instruments.

    /// `a` is in m/s², and `change` is how much the speed moved in km/h since the last reading.
    mutating func pace(_ a: Double, change: Double) {
        if change < 0 {
            shed -= change; if -a <= 1.2 { shedGently -= change }
            shedHard -= change * Self.hardness(-a, 1.2, 3); hardestBrake = max(hardestBrake, -a)
        } else if change > 0 {
            gained += change; if a <= 1 { gainedGently += change }
            gainedHard += change * Self.hardness(a, 1, 2.5); hardestPush = max(hardestPush, a)
        }
    }
    /// How suddenly the car went from one acceleration to another, in m/s³. This is the lurch passengers feel.
    mutating func jolt(_ j: Double, _ dt: Double) {
        steadySeconds += dt
        if j > 0.4 { uneven += dt }
        unevenHard += dt * Self.hardness(j, 0.4, 1.2)
    }
    mutating func corner(_ a: Double, _ dt: Double) {
        guard a > 1 else { return }
        cornering += dt; corneringHard += dt * Self.hardness(a, 2.8, 4.5); hardestCorner = max(hardestCorner, a)
    }

    // MARK: Scores

    /// The added amounts stand for a few ordinary stops or minutes, so a short trip isn't decided by a single moment.
    func score(_ p: Part) -> Int? {
        let minutes = moving / 60
        let v: Double
        switch p {
        case .braking: guard shed > 50 else { return nil }; v = 100 - 250 * shedHard / (shed + 150)
        case .acceleration: guard gained > 50 else { return nil }; v = 100 - 200 * gainedHard / (gained + 150)
        case .cornering: guard cornering >= 10 else { return nil }; v = 100 - 250 * corneringHard / (cornering + 20)
        case .smoothness: guard steadySeconds > 60 else { return nil }; v = 100 - 200 * unevenHard / (steadySeconds + 60)
        case .speed: v = 100 - 250 * overWeighted / (moving + 180)
        case .engine: v = 100 - 1200 * strain / (moving + 180)
        case .economy: v = 55 + 45 * min(1, max(0, (easy / max(1, moving) - 0.4) / 0.5)) - 60 * (longIdle / 60) / (minutes + 10)
        }
        return Int(max(0, min(100, v)).rounded())
    }
    /// The weakest part counts a little extra, so a real problem can't hide behind everything else going well.
    var overall: Int? {
        guard moving >= 60, score(.braking) != nil, score(.acceleration) != nil else { return nil }
        let parts = Part.allCases.compactMap { p in score(p).map { (p.weight, Double($0)) } }
        guard let low = parts.map(\.1).min() else { return nil }
        let mean = parts.reduce(0) { $0 + $1.0 * $1.1 } / parts.reduce(0) { $0 + $1.0 }
        return Int((mean * 0.8 + low * 0.2).rounded())
    }
    var best: Part? { ranked.last { (score($0) ?? 0) >= 85 } }
    var toWorkOn: Part? { ranked.first { (score($0) ?? 100) < 85 } }
    private var ranked: [Part] { Part.allCases.filter { score($0) != nil }.sorted { (score($0)!, -$0.weight) < (score($1)!, -$1.weight) } }

    /// What the score is based on, in numbers.
    func fact(_ p: Part) -> String {
        func share(_ a: Double, _ b: Double) -> String { "\(Int((100 * a / max(0.001, b)).rounded()))%" }
        func g(_ a: Double) -> String { String(format: "%.2f g", a / 9.81) }
        switch p {
        case .braking: return "\(share(shedGently, shed)) of your slowing down was gentle. Hardest: \(g(hardestBrake))."
        case .acceleration: return "\(share(gainedGently, gained)) of your speeding up was gentle. Hardest: \(g(hardestPush))."
        case .cornering: return cornering < 10 ? "Not enough bends to judge." : "Hardest bend: \(g(hardestCorner))."
        case .smoothness: return "The pace changed smoothly for \(share(steadySeconds - uneven, steadySeconds)) of the drive."
        case .speed where (signed ?? 0) > moving * 0.5: return over < 1 ? "Never over the limit." : "Over the limit for \(share(over, moving)) of the drive."
        case .speed: return over < 1 ? "Never over your set \(Int(limit)) km/h." : "Over your set \(Int(limit)) km/h for \(share(over, moving)) of the drive."
        case .engine: return strain < 1 ? "No cold revving, high revs or labouring." : "\(Int(strain.rounded())) s of high revs, labouring or pushing it while cold."
        case .economy: return "\(share(easy, moving)) of the drive at easy revs\(longIdle < 1 ? "" : ", and \(Int((longIdle / 60).rounded(.up))) min of long idling")."
        }
    }
}
