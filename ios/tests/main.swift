import CoreLocation
import Foundation

// Core checks that run without a phone: swiftc ios/KlugerDrive/Core/*.swift ios/tests/main.swift
var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   " : "FAIL ", what); if !ok { failures += 1 } }

DTCDatabase.url = URL(fileURLWithPath: CommandLine.arguments[1])

// ELM327 replies, spaced, unspaced and as the Kluger's K-line answers.
check(ELMParser.messages("41 0C 1A F8") == [[0x41, 0x0C, 0x1A, 0xF8]], "spaced reply")
check(ELMParser.messages("410C1AF8\n410C1AF8").count == 2, "two ECUs")
check(ELMParser.clean("0100\rBUS INIT: ...OK\r41 00 BE 3E B8 11\r\r", command: "0100") == "41 00 BE 3E B8 11", "BUS INIT on its own line")
check(ELMParser.clean("BUS INIT: OK41 00 BE 3E B8 11\r", command: "0100") == "41 00 BE 3E B8 11", "BUS INIT on the same line")
check(ELMParser.isError(ELMParser.clean("BUS INIT: ...ERROR\r", command: "0100")), "BUS INIT error is an error")
check(ELMParser.isError("NO DATA") && ELMParser.isError("?") && !ELMParser.isError("41 0D 32"), "error detection")
check(ELMParser.dtcs("43 01 71 04 20 00 00", mode: 3, isCAN: false) == ["P0171", "P0420"], "K-line codes")
check(ELMParser.dtcs("43 02 01 71 04 20", mode: 3, isCAN: true) == ["P0171", "P0420"], "CAN codes")
check(ELMParser.messages("014\n0: 49 02 01 44 45 4D\n1: 4F 4B 4C 55 47 45 52\n2: 33 4D 5A 46 45 30 36")[0].count == 20, "multi-frame VIN")

var r = Readings()
PIDTable.decode(0x0C, [0x1A, 0xF8], into: &r); PIDTable.decode(0x05, [130], into: &r); PIDTable.decode(0x06, [0x8F], into: &r); PIDTable.decode(0x03, [2, 0], into: &r)
check(r["rpm"] == 1726 && r["coolant"] == 90 && r.texts["fuelsys"] == "Closed loop", "PID decoding")
check(DTCDatabase.describe("P0171").title == "System too lean (Bank 1)" && DTCDatabase.describe("P0171").note != nil, "code database")
check(DTCDatabase.describe("P0399").severity == .high, "unknown misfire-family code")

let cases: [(String, VoiceCommand)] = [
    ("Take me home", .goHome), ("Navigate to Bunnings Alexandria", .navigate("bunnings alexandria")), ("find petrol", .nearby("petrol station")), ("Find the nearest coffee.", .nearby("coffee")),
    ("Call Sam", .call("sam")), ("Message Sam saying I'm running late", .message("sam", "i'm running late")), ("play some music", .play(nil)), ("Play Midnight Oil", .play("midnight oil")),
    ("skip this song", .next), ("stop navigation", .stopNavigation), ("How's my car?", .engine), ("any codes?", .codes), ("how much petrol have I got", .fuel), ("will it rain today", .weather),
    ("where did I park", .parked), ("when will I arrive", .eta), ("pause", .pause), ("go to work", .goWork), ("I'm hungry", .nearby("fast food")), ("take me to the train station", .navigate("the train station")),
]
for (s, want) in cases { let got = VoiceCommand.parse(s); check(got == want, "“\(s)” → \(got)") }

// A 1 km L-shaped route: 500 m north, then 500 m east.
let a = CLLocationCoordinate2D(latitude: -33.86, longitude: 151.2), b = CLLocationCoordinate2D(latitude: -33.86 + 500 / 111_320, longitude: 151.2)
let c = CLLocationCoordinate2D(latitude: b.latitude, longitude: 151.2 + 500 / (111_320 * cos(b.latitude * .pi / 180)))
var t = RouteTracker(points: [a, b, c])
check(abs(t.total - 1000) < 3, "route length \(t.total)")
let mid = t.position(at: 250)!
let fix = t.update(mid.coordinate)!
check(abs(fix.along - 250) < 2 && fix.offset < 1 && abs(fix.bearing) < 1, "progress on first leg")
let f2 = t.update(t.position(at: 800)!.coordinate)!
check(abs(f2.along - 800) < 3 && abs(f2.bearing - 90) < 1, "progress on second leg")
let bend = t.slice(from: 468, to: 534)
check(bend.count == 3 && abs(RouteTracker.metres(bend[0], bend[1]) - 32) < 1 && abs(RouteTracker.metres(bend[1], bend[2]) - 34) < 1, "turn arrow follows the corner")
check(t.slice(from: -900, to: 100).count == 2 && t.slice(from: 1200, to: 1300).isEmpty, "slices stay on the route")
let east = RouteTracker.offset(b, metres: 50, bearing: 90)
check(abs(RouteTracker.metres(b, east) - 50) < 0.5 && abs(RouteTracker.bearing(b, east) - 90) < 1, "offset point")
check(t.update(.init(latitude: -33.87, longitude: 151.21))!.offset > 500, "off route")
check(Maneuver.spoken("Turn left onto Macquarie St") == "Turn left onto Macquarie Street", "speech expands St")
check(Maneuver.symbol("At the roundabout, take the second exit") == "arrow.clockwise", "roundabout symbol")
check(Maneuver.distance(1234) == "1.2 km" && Maneuver.distance(260) == "250 m", "distances")

check(Maneuver.spoken("Turn left onto St Kilda Rd") == "Turn left onto Saint Kilda Road", "speech keeps Saint")
check(Maneuver.symbol("Continue onto Wright St") == "arrow.up" && Maneuver.symbol("Continue on Frampton Ave") == "arrow.up", "street names don't pick the arrow")
check(Maneuver.symbol("Turn right onto Left Bank Rd") == "arrow.turn.up.right" && Maneuver.symbol("Take the exit on the left") == "arrow.up.left" && Maneuver.symbol("Keep right at the fork") == "arrow.up.right" && Maneuver.symbol("The destination is on your left") == "mappin.and.ellipse", "arrows")
check(VoiceCommand.parse("tell me the weather") == .weather && VoiceCommand.parse("tell Sam that I'm late") == .message("sam", "i'm late"), "tell me isn't a message")
check(VoiceCommand.parse("take me to home") == .goHome && VoiceCommand.parse("navigate to the nearest petrol station") == .nearby("petrol station"), "home and nearest")
check(VoiceCommand.parse("when is the next train") != .weather && VoiceCommand.parse("show me the details") != .eta && VoiceCommand.parse("is it raining") == .weather, "whole words only")
do {
    var d = DriveAnalyzer(), v = Readings()
    v.numbers = ["speed": 0, "rpm": 0]; _ = d.ingest(v, at: 1_000)
    v.numbers = ["speed": 30, "rpm": 1500]; _ = d.ingest(v, at: 1_600); _ = d.ingest(v, at: 1_610)
    check(d.trip.duration == 10, "a trip starts with the engine")
}

// The whole chain on the demo car.
Task { @MainActor in
    let sim = SimTransport(), elm = ELM327(sim)
    do {
        try await sim.connect()
        try await elm.start { _ in }
        let sup = try await elm.supported()
        check(sup.contains(0x0C) && sup.contains(0x42) && !sup.contains(0x5C), "supported PIDs (\(sup.count))")
        check(await elm.info(2) == "DEMOKLUGER3MZFE06", "VIN")
        check(try await elm.readDTCs(3) == ["P0171", "P0420"], "reads codes")
        async let x = elm.query(1, 0x0D), y = elm.query(1, 0x0C)
        let (s, q) = try await (x, y)
        check(s.first?.count == 1 && q.first?.count == 2, "overlapping commands stay in order")
        var drive = DriveAnalyzer(), health = HealthAnalyzer(), time = 1_000_000.0
        var v = Readings(); v.numbers = ["speed": 0, "rpm": 700, "coolant": 90, "maf": 4, "load": 20, "stft1": 2, "ltft1": 12, "volts": 14.1]; v.texts["fuelsys"] = "Closed loop"
        for _ in 0..<100 { _ = drive.ingest(v, at: time); health.ingest(v, at: time); time += 0.5 }
        var events: [DriveEventType] = [], launch: Double?
        for i in 0...40 { v.numbers["speed"] = min(105, Double(i) * 6.5); v.numbers["rpm"] = 3500; for e in drive.ingest(v, at: time) { if case .event(let k) = e { events.append(k) }; if case .zeroTo100(let z) = e { launch = z } }; time += 0.5 }
        check(events.contains(.harshAccel) && launch.map { $0 > 6 && $0 < 9 } == true, "launch detected: \(launch ?? 0) s")
        var fs = FaultState(); fs.stored = ["P0171"]; fs.scannedAt = Date()
        let h = health.evaluate(fs)
        check(h.findings.contains { $0.title.contains("Bank 1 running lean") } && h.score < 90, "health spots the lean bank, score \(h.score)")
        check(try await elm.clearDTCs(), "clears codes")
        check(try await elm.readDTCs(3).isEmpty, "codes gone after clearing")
        sim.disconnect(); elm.close()
        do { _ = try await elm.send("ATI"); check(false, "send after close fails") } catch { check(true, "send after close fails") }
    } catch { check(false, "demo chain: \(error)") }
    print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
    exit(failures == 0 ? 0 : 1)
}
RunLoop.main.run()
