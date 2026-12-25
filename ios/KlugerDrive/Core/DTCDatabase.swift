import Foundation

struct TroubleCode: Identifiable {
    enum Severity: Int { case low = 1, moderate, high
        var label: String { ["Low", "Moderate", "High"][rawValue - 1] } }
    let code: String, title: String, severity: Severity
    let causes: [String], fix: String, note: String?
    var id: String { code }
}

/// Reads dtc.json, which is exported from the scanner's js/dtc.js.
enum DTCDatabase {
    private struct File: Decodable {
        struct Guide: Decodable { let severity: Int; let causes: [String]; let fix: String; let note: String? }
        let codes: [String: String]; let guide: [String: Guide]
    }
    static var url: URL? = Bundle.main.url(forResource: "dtc", withExtension: "json")
    private static let file: File? = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(File.self, from: $0) }

    static func describe(_ code: String) -> TroubleCode {
        let c = Array(code), guide = file?.guide[code]
        let areas: [Character: String] = ["0": "Fuel, air and emissions", "1": "Fuel and air metering", "2": "Injector circuit", "3": "Ignition or misfire",
                                          "4": "Emission controls", "5": "Speed and idle control", "6": "Engine computer", "7": "Transmission",
                                          "8": "Transmission", "9": "Transmission"]
        let systems: [Character: String] = ["P": "Powertrain", "B": "Body", "C": "Chassis", "U": "Network"]
        var fallback = (systems[c[0]] ?? "Unknown") + " fault"
        if c[0] == "P", c.count > 2, let a = areas[c[2]] { fallback = a + " fault" }
        var sev = 2
        if c[0] == "P", c.count > 2 { sev = c[2] == "3" ? 3 : c[2] == "4" ? 1 : 2 }
        return TroubleCode(code: code, title: file?.codes[code] ?? fallback, severity: .init(rawValue: guide?.severity ?? sev) ?? .moderate,
                           causes: guide?.causes ?? [], fix: guide?.fix ?? "Look up this code for your exact model, and check the wiring and connectors for the related part.",
                           note: guide?.note)
    }
}
