import Foundation

/// Demo car: simulates the engine and an ELM327, so every screen runs exactly as it would in the Kluger.
@MainActor final class SimTransport: OBDTransport {
    let name = "Demo Kluger"
    var onData: ((String) -> Void)?
    var onDisconnect: (() -> Void)?

    private struct Leg { let secs, target, accel: Double; var coldRev = false }
    private let legs: [Leg] = [.init(secs: 6, target: 0, accel: 0), .init(secs: 14, target: 50, accel: 1.6), .init(secs: 25, target: 58, accel: 1),
                               .init(secs: 8, target: 0, accel: 2.5), .init(secs: 14, target: 100, accel: 3.4), .init(secs: 35, target: 108, accel: 1),
                               .init(secs: 20, target: 96, accel: 1), .init(secs: 6, target: 40, accel: 3.0), .init(secs: 25, target: 62, accel: 1.2),
                               .init(secs: 40, target: 0, accel: 2), .init(secs: 15, target: 80, accel: 2.2), .init(secs: 40, target: 78, accel: 1),
                               .init(secs: 10, target: 0, accel: 1.6)]
    private var leg = 0, legT = 0.0, t = 0.0
    private(set) var speed = 0.0
    private var rpm = 0.0, coolant = 62.0, iat = 28.0, throttle = 15.0, load = 20.0, map = 40.0, maf = 4.0, fuel = 34.0, cat = 300.0, o2 = 0.0
    private var stft1 = 0.0, stft2 = 0.0, closedLoop = true
    private var stored = ["P0171", "P0420"], pending = ["P0442"], clearedAt: Double?
    private var loop: Task<Void, Never>?

    /// When a map route is being previewed, the demo car follows the map's speed.
    var speedOverride: Double?

    func connect() async throws {
        for _ in 0..<60 { step(0.1) }
        loop = Task { [weak self] in
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)); self?.step(0.1) }
        }
    }
    func disconnect() { loop?.cancel(); onDisconnect?() }

    private func step(_ dt: Double) {
        t += dt; legT += dt
        if legT > legs[leg].secs { leg = (leg + 1) % legs.count; legT = 0 }
        let l = legs[leg], prev = speed
        let target = speedOverride ?? l.target, limit = max(speedOverride != nil ? 2.4 : l.accel, 0.8) * 3.6 * dt
        speed = max(0, speed + min(limit, max(-limit, target - speed)))
        let a = (speed - prev) / 3.6 / dt, ms = speed / 3.6
        let gears = [3.94, 2.19, 1.41, 1.02, 0.74], up = [0.0, 18, 33, 50, 68]
        let gear = (0..<5).last { $0 == 0 || speed > up[$0] + (a > 2 ? 12 : 0) } ?? 0
        let idle = coolant < 60 ? 1050 - coolant * 4 : 700
        let goal = max(idle, ms / 2.24 * gears[gear] * 3.33 * 60 * (speed < 12 ? 1.25 : 1))
        rpm += (goal - rpm) * min(1, dt * 4) + .random(in: -9...9)
        let thr = a < -0.3 ? 13 : min(88, 14 + max(0, a) * 15 + (0.012 * ms * ms + 0.15 * ms) * 0.9)
        throttle += (thr - throttle) * min(1, dt * 6)
        let ld = a < -0.3 ? 12 : min(100, 18 + (throttle - 14) * 1.25 + max(0, a) * 6)
        load += (ld - load) * min(1, dt * 5)
        map = min(100, 25 + load * 0.78)
        maf = max(1.8, (rpm / 120) * (map * 1000 / (287.05 * (iat + 273.15))) * 0.0033 * (0.45 + load / 250) * 1000 * 0.92)
        coolant += (coolant < 88 ? 0.35 + load / 250 : (89 + load / 25 - coolant) * 0.05) * dt * 3
        iat += ((speed < 5 ? 42 : 30) - iat) * dt * 0.02
        cat += (480 + load * 3.2 - cat) * dt * 0.05
        fuel = max(5, fuel - maf * dt / (14.7 * 745) / 72 * 100)
        closedLoop = coolant > 45 && a > -1
        stft1 = closedLoop ? 2.3 * sin(t * 2.7) + .random(in: -1.5...1.5) + (speed < 3 ? 4 : 0) : 0
        stft2 = closedLoop ? 1.8 * sin(t * 3.1 + 1) + .random(in: -1.2...1.2) : 0
        o2 += dt * (1.2 + .random(in: 0...1))
        // A cleared lean code returns as pending: the fault is still there.
        if let c = clearedAt, t - c > 90, !pending.contains("P0171") { pending.append("P0171") }
    }

    private func bytes(_ pid: Int) -> [Int]? {
        func c(_ v: Double) -> Int { Int(max(0, min(255, v.rounded()))) }
        func w(_ v: Double) -> [Int] { let i = Int(max(0, min(65535, v.rounded()))); return [i >> 8, i & 255] }
        func tr(_ v: Double) -> Int { c(v * 1.28 + 128) }
        let since = clearedAt.map { t - $0 }
        switch pid {
        case 0x01: return [(stored.isEmpty ? 0 : 0x80) | stored.count, 0x07, 0x65, since != nil ? 0x65 : 0x04]
        case 0x03: return [closedLoop ? 2 : 4, 0]
        case 0x04: return [c(load * 2.55)]
        case 0x05: return [c(coolant + 40)]
        case 0x06: return [tr(stft1)]
        case 0x07: return [tr(min(11.7, (since ?? 999) * 0.12))]
        case 0x08: return [tr(stft2)]
        case 0x09: return [tr(min(3.9, (since ?? 999) * 0.04))]
        case 0x0C: return w(rpm * 4)
        case 0x0D: return [c(speed)]
        case 0x0E: return [c((speed < 2 ? 10 : 34 - load * 0.25) * 2 + 128)]
        case 0x0F: return [c(iat + 40)]
        case 0x10: return w(maf * 100)
        case 0x11: return [c(throttle * 2.55)]
        case 0x13: return [0x33]
        case 0x15: return [c((0.62 + 0.22 * sin(o2 * 2.1)) * 200), 0xFF]
        case 0x19: return [c((0.68 + 0.05 * sin(o2 * 0.4)) * 200), 0xFF]
        case 0x1C: return [3]
        case 0x1F: return w(t)
        case 0x21: return w(stored.isEmpty ? 0 : 412)
        case 0x2F: return [c(fuel * 2.55)]
        case 0x30: return [since == nil ? 37 : 0]
        case 0x31: return w(since == nil ? 1843 : 0)
        case 0x33: return [101]
        case 0x3C: return w((cat + 40) * 10)
        case 0x3D: return w((cat + 25) * 10)
        case 0x42: return w((14.05 + .random(in: 0...0.1)) * 1000)
        case 0x44: return w((closedLoop ? 1 : 0.92) * 32768)
        case 0x46: return [64]
        case 0x49: return [c((throttle * 0.9 + 1) * 2.55)]
        default: return nil
        }
    }

    func respond(_ raw: String) -> String {
        let cmd = raw.filter { !$0.isWhitespace }.uppercased()
        switch cmd {
        case "ATZ", "ATI": return "ELM327 v1.5"
        case "ATRV": return "14.1V"
        case "ATDPN": return "A6"
        case "ATDP": return "AUTO, ISO 15765-4 (CAN 11/500)"
        default: if cmd.hasPrefix("AT") { return "OK" }
        }
        func f(_ b: [Int]) -> String { b.map(hex2).joined(separator: " ") }
        func enc(_ list: [String]) -> [Int] {
            list.flatMap { code -> [Int] in
                let c = Array(code), sys = ["P", "C", "B", "U"].firstIndex(of: String(c[0])) ?? 0
                return [sys << 6 | Int(String(c[1]))! << 4 | Int(String(c[2]), radix: 16)!, Int(String(c[3...4]), radix: 16)!]
            }
        }
        let a = Array(cmd)
        guard a.count >= 2, let mode = Int(String(a[0...1]), radix: 16) else { return "?" }
        let pid = a.count >= 4 ? Int(String(a[2...3]), radix: 16) ?? 0 : 0
        switch mode {
        case 1:
            if pid % 0x20 == 0 {
                guard pid <= 0x40 else { return "NO DATA" }
                var b = [0, 0, 0, 0]
                for i in 0..<32 where bytes(pid + i + 1) != nil || (i == 31 && pid < 0x40) { b[i >> 3] |= 0x80 >> (i & 7) }
                return f([0x41, pid] + b)
            }
            return bytes(pid).map { f([0x41, pid] + $0) } ?? "NO DATA"
        case 3: return f([0x43, stored.count] + enc(stored))
        case 7: return f([0x47, pending.count] + enc(pending))
        case 0x0A: return f([0x4A, 1] + enc(["P0420"]))
        case 4: stored = []; pending = []; clearedAt = t; return "44"
        case 9 where pid == 2:
            let all = [0x49, 0x02, 0x01] + "DEMOKLUGER3MZFE06".unicodeScalars.map { Int($0.value) }
            return "014\r0: \(f(Array(all[0..<6])))\r1: \(f(Array(all[6..<13])))\r2: \(f(Array(all[13..<20])))"
        default: return "NO DATA"
        }
    }

    func write(_ text: String) throws {
        let cmd = text.replacingOccurrences(of: "\r", with: "")
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(cmd.hasPrefix("AT") ? 10 : 25))
            guard let self else { return }
            self.onData?(self.respond(cmd) + "\r\r>")
        }
    }
}
