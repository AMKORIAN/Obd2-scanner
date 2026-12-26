import Foundation

/// SAE J1979 Mode 01 sensor definitions, ported from the Pulse OBD web scanner (js/pids.js).
struct Signal: Identifiable {
    let key: String, pid: Int, category: String
    let name: String, short: String, unit: String
    let min: Double?, max: Double?, decimals: Int
    let number: (([Int]) -> Double?)?
    let text: (([Int]) -> String)?
    var id: String { key }
}

struct PIDDefinition { let pid: Int, bytes: Int; let signals: [Signal] }

struct Readings {
    var numbers: [String: Double] = [:]
    var texts: [String: String] = [:]
    subscript(_ k: String) -> Double? { numbers[k] }
}

func hex2(_ n: Int) -> String { String(format: "%02X", n) }

enum PIDTable {
    static let locations = ["Bank 1 Sensor 1", "Bank 1 Sensor 2", "Bank 1 Sensor 3", "Bank 1 Sensor 4",
                            "Bank 2 Sensor 1", "Bank 2 Sensor 2", "Bank 2 Sensor 3", "Bank 2 Sensor 4"]
    static let shortLocations = ["B1S1", "B1S2", "B1S3", "B1S4", "B2S1", "B2S2", "B2S3", "B2S4"]

    static let staticPIDs: Set<Int> = [0x13, 0x1C, 0x1D, 0x1E, 0x51, 0x63]
    static let specialPIDs: Set<Int> = [0x00, 0x20, 0x40, 0x60, 0x80, 0xA0, 0xC0, 0xE0, 0x01, 0x02, 0x41, 0x4F, 0x50, 0x5F]
    static let fastPIDs = [0x0C, 0x0D, 0x04, 0x11, 0x10, 0x0B]
    /// While the phone is hot: revs, speed and air for the trip, then coolant and voltage for the warnings.
    static let calmFast: Set<Int> = [0x0C, 0x0D, 0x10, 0x0B], calmWatch = [0x05, 0x42]
    static let mediumPIDs = [0x05, 0x03, 0x06, 0x07, 0x08, 0x09, 0x49, 0x42, 0x0F]

    private static func u16(_ d: [Int]) -> Double { Double(d[0] * 256 + d[1]) }
    private static func s16(_ d: [Int]) -> Double { let v = u16(d); return v > 32767 ? v - 65536 : v }
    private static func pct(_ d: [Int]) -> Double? { Double(d[0]) * 100 / 255 }
    private static func trim(_ d: [Int]) -> Double? { Double(d[0] - 128) * 100 / 128 }
    private static func temp(_ d: [Int]) -> Double? { Double(d[0] - 40) }
    private static func catTemp(_ d: [Int]) -> Double? { u16(d) / 10 - 40 }

    private static let fuelSystem = [0: "Off", 1: "Open loop (warming up)", 2: "Closed loop", 4: "Open loop (load/decel)",
                                     8: "Open loop (system fault)", 16: "Closed loop (feedback fault)"]
    private static let secondaryAir = [1: "Upstream", 2: "Downstream of catalyst", 4: "From outside / off", 8: "Pump on for diagnostics"]
    private static let standards = [1: "OBD-II (CARB)", 2: "OBD (EPA)", 3: "OBD and OBD-II", 4: "OBD-I", 5: "Not OBD compliant",
                                    6: "EOBD (Europe)", 7: "EOBD and OBD-II", 8: "EOBD and OBD", 9: "EOBD, OBD and OBD-II",
                                    10: "JOBD (Japan)", 11: "JOBD and OBD-II", 12: "JOBD and EOBD", 13: "JOBD, EOBD and OBD-II"]
    private static let fuels = [0: "Not available", 1: "Petrol", 2: "Methanol", 3: "Ethanol", 4: "Diesel", 5: "LPG", 6: "CNG",
                                7: "Propane", 8: "Electric", 9: "Bifuel petrol", 12: "Bifuel LPG", 17: "Hybrid petrol"]

    static let definitions: [Int: PIDDefinition] = {
        var out: [Int: PIDDefinition] = [:]
        func num(_ pid: Int, _ bytes: Int, _ cat: String, _ key: String, _ name: String, _ short: String, _ unit: String,
                 _ lo: Double?, _ hi: Double?, _ dp: Int, _ f: @escaping ([Int]) -> Double?) {
            let s = Signal(key: key, pid: pid, category: cat, name: name, short: short, unit: unit, min: lo, max: hi, decimals: dp, number: f, text: nil)
            out[pid] = PIDDefinition(pid: pid, bytes: bytes, signals: (out[pid]?.signals ?? []) + [s])
        }
        func txt(_ pid: Int, _ bytes: Int, _ cat: String, _ key: String, _ name: String, _ short: String, _ f: @escaping ([Int]) -> String) {
            out[pid] = PIDDefinition(pid: pid, bytes: bytes, signals: [Signal(key: key, pid: pid, category: cat, name: name, short: short, unit: "",
                                                                               min: nil, max: nil, decimals: 0, number: nil, text: f)])
        }
        txt(0x03, 2, "Fuel", "fuelsys", "Fuel system status", "Fuel loop") { fuelSystem[$0[0]] ?? "0x" + hex2($0[0]) }
        num(0x04, 1, "Engine", "load", "Calculated engine load", "Load", "%", 0, 100, 0, pct)
        num(0x05, 1, "Engine", "coolant", "Coolant temperature", "Coolant", "°C", -40, 130, 0, temp)
        num(0x06, 1, "Fuel", "stft1", "Short-term fuel trim, Bank 1", "STFT B1", "%", -25, 25, 1, trim)
        num(0x07, 1, "Fuel", "ltft1", "Long-term fuel trim, Bank 1", "LTFT B1", "%", -25, 25, 1, trim)
        num(0x08, 1, "Fuel", "stft2", "Short-term fuel trim, Bank 2", "STFT B2", "%", -25, 25, 1, trim)
        num(0x09, 1, "Fuel", "ltft2", "Long-term fuel trim, Bank 2", "LTFT B2", "%", -25, 25, 1, trim)
        num(0x0A, 1, "Fuel", "fuelpress", "Fuel pressure (gauge)", "Fuel press", "kPa", 0, 765, 0) { Double($0[0] * 3) }
        num(0x0B, 1, "Air", "map", "Intake manifold pressure", "MAP", "kPa", 0, 105, 0) { Double($0[0]) }
        num(0x0C, 2, "Engine", "rpm", "Engine speed", "RPM", "rpm", 0, 7000, 0) { u16($0) / 4 }
        num(0x0D, 1, "Vehicle", "speed", "Vehicle speed", "Speed", "km/h", 0, 200, 0) { Double($0[0]) }
        num(0x0E, 1, "Ignition", "timing", "Ignition timing advance", "Timing", "°", -10, 50, 1) { Double($0[0]) / 2 - 64 }
        num(0x0F, 1, "Air", "iat", "Intake air temperature", "Intake air", "°C", -40, 100, 0, temp)
        num(0x10, 2, "Air", "maf", "Mass air flow rate", "MAF", "g/s", 0, 200, 2) { u16($0) / 100 }
        num(0x11, 1, "Engine", "throttle", "Throttle position", "Throttle", "%", 0, 100, 0, pct)
        txt(0x12, 1, "Emissions", "secair", "Commanded secondary air status", "Sec. air") { secondaryAir[$0[0]] ?? "0x" + hex2($0[0]) }
        txt(0x13, 1, "Oxygen", "o2present", "Oxygen sensors present", "O2 sensors") { d in
            let l = shortLocations.enumerated().filter { d[0] & (1 << $0.offset) != 0 }.map(\.element)
            return l.isEmpty ? "none" : l.joined(separator: ", ")
        }
        txt(0x1C, 1, "Info", "obdstd", "OBD standard", "OBD std") { standards[$0[0]] ?? "Type \($0[0])" }
        txt(0x1E, 1, "Info", "pto", "Auxiliary input (PTO)", "PTO") { $0[0] & 1 == 1 ? "Active" : "Inactive" }
        num(0x1F, 2, "Engine", "runtime", "Run time since engine start", "Run time", "s", 0, 65535, 0) { u16($0) }
        num(0x21, 2, "Diagnostics", "milDist", "Distance with engine light on", "Light-on dist", "km", nil, nil, 0) { u16($0) }
        num(0x22, 2, "Fuel", "frpRel", "Fuel rail pressure (rel. to vacuum)", "Rail press", "kPa", nil, nil, 1) { u16($0) * 0.079 }
        num(0x23, 2, "Fuel", "frpGauge", "Fuel rail gauge pressure", "Rail press", "kPa", nil, nil, 0) { u16($0) * 10 }
        num(0x2C, 1, "Emissions", "egrCmd", "Commanded EGR", "EGR cmd", "%", 0, 100, 0, pct)
        num(0x2D, 1, "Emissions", "egrErr", "EGR error", "EGR err", "%", nil, nil, 1, trim)
        num(0x2E, 1, "Emissions", "purge", "Commanded evaporative purge", "EVAP purge", "%", 0, 100, 0, pct)
        num(0x2F, 1, "Fuel", "fuelLevel", "Fuel tank level", "Fuel level", "%", 0, 100, 0, pct)
        num(0x30, 1, "Diagnostics", "warmups", "Warm-ups since codes cleared", "Warm-ups", "", nil, nil, 0) { Double($0[0]) }
        num(0x31, 2, "Diagnostics", "clrDist", "Distance since codes cleared", "Since clear", "km", nil, nil, 0) { u16($0) }
        num(0x32, 2, "Emissions", "evapPress", "EVAP system vapour pressure", "EVAP press", "Pa", nil, nil, 1) { s16($0) / 4 }
        num(0x33, 1, "Air", "baro", "Barometric pressure", "Baro", "kPa", 60, 110, 0) { Double($0[0]) }
        num(0x3C, 2, "Emissions", "cat11", "Catalyst temperature B1S1", "Cat B1S1", "°C", 0, 900, 0, catTemp)
        num(0x3D, 2, "Emissions", "cat21", "Catalyst temperature B2S1", "Cat B2S1", "°C", 0, 900, 0, catTemp)
        num(0x3E, 2, "Emissions", "cat12", "Catalyst temperature B1S2", "Cat B1S2", "°C", 0, 900, 0, catTemp)
        num(0x3F, 2, "Emissions", "cat22", "Catalyst temperature B2S2", "Cat B2S2", "°C", 0, 900, 0, catTemp)
        num(0x42, 2, "Electrical", "volts", "Control module voltage", "Voltage", "V", 8, 16, 2) { u16($0) / 1000 }
        num(0x43, 2, "Engine", "absLoad", "Absolute load value", "Abs load", "%", 0, 100, 0) { u16($0) * 100 / 255 }
        num(0x44, 2, "Fuel", "lambdaCmd", "Commanded air-fuel ratio (λ)", "λ cmd", "λ", 0.7, 1.3, 3) { u16($0) * 2 / 65536 }
        num(0x45, 1, "Engine", "relThrottle", "Relative throttle position", "Rel throttle", "%", 0, 100, 0, pct)
        num(0x46, 1, "Air", "ambient", "Ambient air temperature", "Outside", "°C", -20, 60, 0, temp)
        num(0x47, 1, "Engine", "throttleB", "Absolute throttle position B", "Throttle B", "%", 0, 100, 0, pct)
        num(0x48, 1, "Engine", "throttleC", "Absolute throttle position C", "Throttle C", "%", 0, 100, 0, pct)
        num(0x49, 1, "Engine", "pedalD", "Accelerator pedal position D", "Pedal D", "%", 0, 100, 0, pct)
        num(0x4A, 1, "Engine", "pedalE", "Accelerator pedal position E", "Pedal E", "%", 0, 100, 0, pct)
        num(0x4B, 1, "Engine", "pedalF", "Accelerator pedal position F", "Pedal F", "%", 0, 100, 0, pct)
        num(0x4C, 1, "Engine", "throttleCmd", "Commanded throttle actuator", "Throttle cmd", "%", 0, 100, 0, pct)
        num(0x4D, 2, "Diagnostics", "milTime", "Time run with engine light on", "Light-on time", "min", nil, nil, 0) { u16($0) }
        num(0x4E, 2, "Diagnostics", "clrTime", "Time since codes cleared", "Time since clear", "min", nil, nil, 0) { u16($0) }
        txt(0x51, 1, "Info", "fuelType", "Fuel type", "Fuel type") { fuels[$0[0]] ?? "Type \($0[0])" }
        num(0x52, 1, "Fuel", "ethanol", "Ethanol fuel percentage", "Ethanol", "%", 0, 100, 0, pct)
        num(0x53, 2, "Emissions", "evapAbs", "Absolute EVAP vapour pressure", "EVAP abs", "kPa", nil, nil, 2) { u16($0) / 200 }
        num(0x59, 2, "Fuel", "frpAbs", "Fuel rail absolute pressure", "Rail abs", "kPa", nil, nil, 0) { u16($0) * 10 }
        num(0x5A, 1, "Engine", "relPedal", "Relative accelerator pedal position", "Rel pedal", "%", 0, 100, 0, pct)
        num(0x5B, 1, "Electrical", "hybridSoc", "Hybrid battery remaining life", "Hybrid SoC", "%", 0, 100, 0, pct)
        num(0x5C, 1, "Engine", "oilTemp", "Engine oil temperature", "Oil temp", "°C", -40, 150, 0, temp)
        num(0x5D, 2, "Fuel", "injTiming", "Fuel injection timing", "Inj timing", "°", nil, nil, 1) { u16($0) / 128 - 210 }
        num(0x5E, 2, "Fuel", "fuelRate", "Engine fuel rate", "Fuel rate", "L/h", 0, 40, 2) { u16($0) / 20 }
        num(0x61, 1, "Engine", "demandTorque", "Driver's demand engine torque", "Demand tq", "%", nil, nil, 0) { Double($0[0] - 125) }
        num(0x62, 1, "Engine", "actualTorque", "Actual engine torque", "Actual tq", "%", nil, nil, 0) { Double($0[0] - 125) }
        num(0x63, 2, "Engine", "refTorque", "Engine reference torque", "Ref torque", "Nm", nil, nil, 0) { u16($0) }
        num(0xA6, 4, "Vehicle", "odometer", "Odometer", "Odometer", "km", nil, nil, 1) {
            Double(($0[0] << 24) + ($0[1] << 16) + ($0[2] << 8) + $0[3]) / 10
        }
        for i in 0..<8 {
            let loc = locations[i], sh = shortLocations[i]
            num(0x14 + i, 2, "Oxygen", "o2v\(i)", "O2 sensor voltage, \(loc)", "O2 \(sh)", "V", 0, 1.275, 3) { Double($0[0]) / 200 }
            num(0x14 + i, 2, "Oxygen", "o2t\(i)", "O2 sensor fuel trim, \(loc)", "O2 trim \(sh)", "%", -25, 25, 1) {
                $0[1] == 0xFF ? nil : Double($0[1] - 128) * 100 / 128
            }
            num(0x24 + i, 4, "Oxygen", "wl\(i)", "A/F sensor λ, \(loc)", "λ \(sh)", "λ", 0.5, 1.5, 3) { u16($0) * 2 / 65536 }
            num(0x24 + i, 4, "Oxygen", "wv\(i)", "A/F sensor voltage, \(loc)", "AFV \(sh)", "V", 0, 8, 3) { Double($0[2] * 256 + $0[3]) * 8 / 65536 }
            num(0x34 + i, 4, "Oxygen", "wcl\(i)", "A/F sensor λ, \(loc) (current type)", "λ \(sh)", "λ", 0.5, 1.5, 3) { u16($0) * 2 / 65536 }
            num(0x34 + i, 4, "Oxygen", "wci\(i)", "A/F sensor current, \(loc)", "AFmA \(sh)", "mA", -5, 5, 3) { Double($0[2] * 256 + $0[3]) / 256 - 128 }
        }
        return out
    }()

    static let signals: [String: Signal] = {
        var out: [String: Signal] = [:]
        for d in definitions.values { for s in d.signals { out[s.key] = s } }
        return out
    }()

    static func decode(_ pid: Int, _ data: [Int], into r: inout Readings) {
        guard let def = definitions[pid], data.count >= def.bytes else { return }
        for s in def.signals {
            if let f = s.number, let v = f(data), v.isFinite { r.numbers[s.key] = v }
            if let f = s.text { r.texts[s.key] = f(data) }
        }
    }
}

struct Monitor: Identifiable { let name: String, complete: Bool; var id: String { name } }
struct MonitorStatus {
    let engineLight: Bool, count: Int, monitors: [Monitor]

    init?(_ d: [Int]) {
        guard d.count >= 4 else { return nil }
        engineLight = d[0] & 0x80 != 0
        count = d[0] & 0x7F
        let continuous = ["Misfire", "Fuel system", "Comprehensive components"]
        let spark = ["Catalyst", "Heated catalyst", "Evaporative system", "Secondary air system",
                     "A/C refrigerant", "Oxygen sensor", "Oxygen sensor heater", "EGR / VVT system"]
        var list: [Monitor] = []
        for (b, n) in continuous.enumerated() where d[1] & (1 << b) != 0 { list.append(Monitor(name: n, complete: d[1] & (1 << (b + 4)) == 0)) }
        for (b, n) in spark.enumerated() where d[2] & (1 << b) != 0 { list.append(Monitor(name: n, complete: d[3] & (1 << b) == 0)) }
        monitors = list
    }
}
