import Foundation

struct HealthFinding: Identifiable, Codable, Hashable {
    enum Level: Int, Codable { case critical, warning, info, ok }
    let system: String, level: Level, title: String
    var detail = "", advice = "", deduct = 0.0
    var id: String { system + title }
}

struct HealthReport: Codable, Hashable {
    static let systems = ["Fault codes", "Fuel & air", "Ignition & idle", "Cooling", "Electrical", "Emissions"]
    let score: Int, scores: [String: Int], findings: [HealthFinding], confidence: Double
    var grade: String { letterGrade(score) }
}

struct FaultState: Codable, Hashable {
    var stored: [String] = [], pending: [String] = [], permanent: [String] = []
    var monitors: MonitorStatus?, scannedAt: Date?
}

/// Engine-health heuristics ported from js/analysis.js, tuned for the 3MZ-FE.
struct HealthAnalyzer {
    private struct Series {
        var values: [Double] = []; let cap: Int
        /// Over everything added, not only the recent values kept above.
        var sum = 0.0, n = 0
        var average: Double { sum / Double(max(1, n)) }
        mutating func add(_ v: Double) { sum += v; n += 1; values.append(v); if values.count > cap { values.removeFirst(cap / 10) } }
        var count: Int { values.count }
        var mean: Double { values.isEmpty ? .nan : values.reduce(0, +) / Double(values.count) }
        var deviation: Double {
            guard values.count > 1 else { return 0 }
            let m = mean
            return (values.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(values.count)).squareRoot()
        }
    }
    private var trims = [Series(cap: 2000), Series(cap: 2000)], trimIdle = [Series(cap: 800), Series(cap: 800)], trimHigh = [Series(cap: 800), Series(cap: 800)]
    private var idleRPM = Series(cap: 600), idleMAF = Series(cap: 600), idleLoad = Series(cap: 600), volts = Series(cap: 600)
    private var rearO2 = [Series(cap: 400), Series(cap: 400)]
    private var coolantMax: Double?, warmAt: Double?, restVolts: Double?
    private var running = 0.0, lastT = 0.0, stoppedSince: Double?

    mutating func ingest(_ v: Readings, at t: Double) {
        let dt = lastT > 0 ? min(5, t - lastT) : 0
        lastT = t
        guard let rpm = v["rpm"] else { return }
        if let u = v["volts"] { if rpm > 500 { volts.add(u) } else { restVolts = u } }
        guard rpm >= 400 else { return }
        running += dt
        let coolant = v["coolant"]
        if let c = coolant {
            coolantMax = max(coolantMax ?? c, c)
            if warmAt == nil && c >= 75 { warmAt = running }
        }
        let warm = (coolant ?? 0) >= 75, closed = v.texts["fuelsys"].map { $0.hasPrefix("Closed") } ?? true
        let speed = v["speed"], idle = (speed ?? 99) < 1
        if idle { stoppedSince = stoppedSince ?? t } else { stoppedSince = nil }
        guard warm else { return }
        if closed {
            for b in 0...1 {
                guard let s = v["stft\(b + 1)"], let l = v["ltft\(b + 1)"] else { continue }
                trims[b].add(s + l)
                if idle { trimIdle[b].add(s + l) } else if rpm > 2000 { trimHigh[b].add(s + l) }
            }
        }
        if let since = stoppedSince, t - since > 4, rpm < 1300 {
            idleRPM.add(rpm)
            if let m = v["maf"] { idleMAF.add(m) }
            if let l = v["load"] { idleLoad.add(l) }
        }
        // Only steady closed-loop cruising: fuel cut on the overrun would look like a worn catalyst.
        if let s = speed, s > 40, closed, (v["load"] ?? 0) > 18 {
            if let o = v["o2v1"] { rearO2[0].add(o) }
            if let o = v["o2v5"] { rearO2[1].add(o) }
        }
    }

    var hasData: Bool { running > 10 }

    /// What's worth keeping with a trip. Averages need a fair number of warm readings behind them.
    func snapshot(_ faults: FaultState) -> TripHealth? {
        guard running > 30 else { return nil }
        let r = evaluate(faults), read = faults.scannedAt != nil
        return TripHealth(score: r.score, systems: r.scores, confidence: r.confidence, trim1: trims[0].n >= 40 ? trims[0].average : nil, trim2: trims[1].n >= 40 ? trims[1].average : nil,
                          volts: volts.n >= 20 ? volts.average : nil, stored: read ? faults.stored : nil, pending: read ? faults.pending : nil)
    }

    func evaluate(_ faults: FaultState) -> HealthReport {
        var f: [HealthFinding] = []
        func add(_ s: String, _ l: HealthFinding.Level, _ t: String, _ d: String = "", _ a: String = "", _ x: Double = 0) {
            f.append(HealthFinding(system: s, level: l, title: t, detail: d, advice: a, deduct: x))
        }
        func fmt(_ v: Double, _ dp: Int = 1) -> String { String(format: "%.\(dp)f", v) }
        func signed(_ v: Double) -> String { (v > 0 ? "+" : "") + fmt(v) }

        if faults.scannedAt != nil {
            let n = faults.stored.count, p = faults.pending.count
            if n > 0 {
                let pts = faults.stored.reduce(0.0) { $0 + [8, 12, 20][DTCDatabase.describe($1).severity.rawValue - 1] }
                add("Fault codes", .critical, "\(n) stored trouble code\(n > 1 ? "s" : "")", faults.stored.joined(separator: ", "),
                    "Open Codes for causes and fixes. Clear them only after a repair, then drive to confirm they stay away.", min(35, pts))
            }
            if p > 0 { add("Fault codes", .warning, "\(p) pending code\(p > 1 ? "s" : "")", faults.pending.joined(separator: ", "),
                           "Seen once so far. They become stored if they appear again on the next drive.", min(15, Double(p) * 5)) }
            if faults.monitors?.engineLight == true { add("Fault codes", .critical, "Check-engine light is on", "", "Driving with the light on can hide a new fault.", 5) }
            if n == 0 && p == 0 { add("Fault codes", .ok, "No trouble codes") }
        } else { add("Fault codes", .info, "Codes not scanned yet") }

        if let m = faults.monitors {
            let open = m.monitors.filter { !$0.complete }.map(\.name)
            if open.isEmpty { add("Emissions", .ok, "All self-checks complete") }
            else { add("Emissions", .info, "\(open.count) self-check\(open.count > 1 ? "s" : "") not finished", open.joined(separator: ", "),
                       "Normal after clearing codes or a battery change. They finish after a few days of mixed driving.") }
        }

        if trims[0].count > 40 {
            for b in 0...1 where trims[b].count > 0 {
                let t = trims[b].mean, a = abs(t), lean = t > 0
                var hint = ""
                if lean, trimIdle[b].count > 20, trimHigh[b].count > 20 {
                    let d = trimIdle[b].mean - trimHigh[b].mean
                    hint = d > 6 ? " Much higher at idle than at speed, a classic sign of a vacuum leak." : d < -4 ? " Rises with load, pointing at fuel delivery or a dirty airflow sensor." : ""
                }
                if a > 20 { add("Fuel & air", .critical, "Bank \(b + 1) running very \(lean ? "lean" : "rich") (\(signed(t))%)",
                                "The computer is \(lean ? "adding" : "removing") \(fmt(a, 0))% fuel to compensate." + hint,
                                lean ? "Check for vacuum leaks, clean the airflow sensor and test fuel pressure." : "Check for leaking injectors, fuel pressure and the A/F sensor.", 22) }
                else if a > 10 { add("Fuel & air", .warning, "Bank \(b + 1) running \(lean ? "lean" : "rich") (\(signed(t))%)", "Outside the ideal ±10% window." + hint,
                                     lean ? "Start with an airflow-sensor clean and a vacuum hose check." : "Check the air filter, injectors and A/F sensor.", 10) }
                else { add("Fuel & air", .ok, "Bank \(b + 1) fuel mix healthy (\(signed(t))%)") }
            }
            if trims[1].count > 0, abs(trims[0].mean - trims[1].mean) > 8 {
                add("Fuel & air", .warning, "The two banks disagree", "Bank 1 \(signed(trims[0].mean))%, bank 2 \(signed(trims[1].mean))%.",
                    "Points at one bank only: an intake gasket, an injector or its A/F sensor.", 6)
            }
        } else { add("Fuel & air", .info, "Collecting fuel-mix data", "Needs a warm engine. \(trims[0].count) of 40 samples.") }

        if idleMAF.count > 20 {
            let m = idleMAF.mean, lo = Kluger.displacement * 0.65, hi = Kluger.displacement * 1.6
            if m < lo { add("Fuel & air", .warning, "Low airflow at idle (\(fmt(m)) g/s)", "A healthy 3.3 L usually reads \(fmt(lo))–\(fmt(hi)) g/s.", "Clean the MAF with proper MAF cleaner and check the air box for leaks.", 6) }
            else if m > hi { add("Fuel & air", .info, "High airflow at idle (\(fmt(m)) g/s)", "Could be the air-con or a high idle.") }
            else { add("Fuel & air", .ok, "Idle airflow normal (\(fmt(m)) g/s)") }
        }

        if idleRPM.count > 30 {
            let m = idleRPM.mean, s = idleRPM.deviation
            if s > 60 { add("Ignition & idle", .warning, "Unstable idle (±\(fmt(s, 0)) rpm)", "Average \(fmt(m, 0)) rpm.",
                            "Often worn plugs, a weak coil, a vacuum leak or a dirty throttle body.", 10) }
            else { add("Ignition & idle", .ok, "Smooth idle (\(fmt(m, 0)) ±\(fmt(s, 0)) rpm)") }
            if m > 900 { add("Ignition & idle", .warning, "High warm idle (\(fmt(m, 0)) rpm)", "Expected about 600–800 rpm.", "Check for vacuum leaks and clean the throttle body.", 5) }
            if m < 520 { add("Ignition & idle", .warning, "Low idle (\(fmt(m, 0)) rpm)", "", "Clean the throttle body. A low idle can stall at the lights.", 5) }
            if idleLoad.count > 0, idleLoad.mean > 38 { add("Ignition & idle", .info, "High load at idle (\(fmt(idleLoad.mean, 0))%)", "Usually the air-con or power steering.") }
        } else { add("Ignition & idle", .info, "Collecting idle data", "Let the warm engine idle for about 30 seconds.") }

        if let c = coolantMax {
            if c >= 110 { add("Cooling", .critical, "Engine overheating (\(fmt(c, 0)) °C)", "Normal is about 85–98 °C.",
                              "Stop safely and let it cool. Check coolant only when cold, then the fans, water pump and hoses.", 35) }
            else if c >= 105 { add("Cooling", .warning, "Running hot (\(fmt(c, 0)) °C peak)", "", "Check the coolant level and that both radiator fans run.", 12) }
            else if warmAt == nil && running > 900 && c < 70 { add("Cooling", .warning, "Not reaching operating temperature", "Only \(fmt(c, 0)) °C after \(Int(running / 60)) min.", "The thermostat is probably stuck open.", 10) }
            else if warmAt != nil { add("Cooling", .ok, "Cooling normal (peak \(fmt(c, 0)) °C)") }
            else { add("Cooling", .info, "Warming up (\(fmt(c, 0)) °C)") }
        }

        if volts.count > 5 {
            let u = volts.mean
            if u < 13 { add("Electrical", .critical, "Low charging voltage (\(fmt(u, 2)) V)", "Should be 13.5–14.7 V with the engine running.", "Have the alternator and battery load-tested. Check terminals and the drive belt.", 18) }
            else if u < 13.4 { add("Electrical", .warning, "Weak charging voltage (\(fmt(u, 2)) V)", "", "Check the battery terminals and test the alternator.", 8) }
            else if u > 15 { add("Electrical", .critical, "Over-charging (\(fmt(u, 2)) V)", "", "The voltage regulator may be failing. Get the alternator checked.", 15) }
            else { add("Electrical", .ok, "Charging system healthy (\(fmt(u, 2)) V)") }
        }
        if let r = restVolts {
            if r < 12.2 { add("Electrical", .warning, "Battery low at rest (\(fmt(r, 2)) V)", "A charged battery rests at about 12.5–12.8 V.", "Charge it and have it load-tested.", 8) }
            else { add("Electrical", .ok, "Battery at rest OK (\(fmt(r, 2)) V)") }
        }

        for b in 0...1 where rearO2[b].count >= 90 {
            if rearO2[b].deviation > 0.15 { add("Emissions", .warning, "Bank \(b + 1) catalytic converter may be weak", "Its rear oxygen sensor is swinging when it should be steady.", "Fix any misfire or fuel-mix issue first.", 8) }
            else { add("Emissions", .ok, "Bank \(b + 1) catalyst looks efficient") }
        }

        var scores: [String: Int] = [:]
        for s in HealthReport.systems {
            let items = f.filter { $0.system == s }
            if items.contains(where: { $0.level != .info }) { scores[s] = Int(max(0, 100 - items.reduce(0) { $0 + $1.deduct } * 2)) }
        }
        let total = f.reduce(0) { $0 + $1.deduct }
        let parts = [Double(trims[0].count) / 40, Double(idleRPM.count) / 30, warmAt != nil ? 1 : 0, faults.scannedAt != nil ? 1 : 0]
        let sorted = f.enumerated().sorted { ($0.element.level.rawValue, -$0.element.deduct, $0.offset) < ($1.element.level.rawValue, -$1.element.deduct, $1.offset) }.map(\.element)
        return HealthReport(score: Int(max(0, min(100, 100 - total)).rounded()), scores: scores, findings: sorted,
                            confidence: parts.reduce(0) { $0 + min(1, $1) } / 4)
    }
}
