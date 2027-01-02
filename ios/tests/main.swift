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
    ("Take me home please", .goHome), ("please take me home", .goHome), ("Take me home, please.", .goHome), ("Could you please take me to work", .goWork), ("find petrol please", .nearby("petrol station")), ("call Sam please", .call("sam")),
    ("How far can I go", .fuel), ("how far until empty", .fuel), ("How far can I go before I run out?", .fuel), ("How far to go", .eta), ("how far is it", .eta),
    ("play Please Please Me", .play("please please me")), ("Play Say Please", .play("say please")), ("please play Say Please", .play("say please")), ("play some music please", .play(nil)),
    ("message Sam saying call me please", .message("sam", "call me please")), ("tell Sam that please means please", .message("sam", "please means please")), ("Message Sam please", .message("sam", "")),
]
for (s, want) in cases { let got = VoiceCommand.parse(s); check(got == want, "“\(s)” → \(got)") }

check(ParkingRule.usable(age: 29, accuracy: 12) && !ParkingRule.usable(age: 31, accuracy: 12) && !ParkingRule.usable(age: 2, accuracy: 150) && !ParkingRule.usable(age: 2, accuracy: -1), "parking needs a recent, accurate position")
check(ParkingRule.leftCar(before: ["207FM"], now: ["Speaker"], deviceGone: true) && !ParkingRule.leftCar(before: ["207FM"], now: ["Speaker"], deviceGone: false) && !ParkingRule.leftCar(before: ["AirPods"], now: ["Speaker"], deviceGone: true) && !ParkingRule.leftCar(before: ["207FM"], now: ["207FM"], deviceGone: true), "only losing 207FM means the car is parked")
check(ParkingRule.standing(speed: 0) && ParkingRule.standing(speed: -1) && !ParkingRule.standing(speed: 14), "a dropout on the road isn't parking")

// Health over many trips.
func point(_ day: Int, _ t1: Double?, _ v: Double? = 14.1, score: Int = 90, km: Double = 10, sure: Double = 1, codes: [String]? = []) -> HealthPoint {
    HealthPoint(id: UUID(), date: Date(timeIntervalSince1970: Double(day) * 86_400), km: km, health: TripHealth(score: score, systems: [:], confidence: sure, trim1: t1, trim2: 1, volts: v, stored: codes, pending: []))
}
let leaning = [1.0, 1.9, 2.6, 4.1, 4.8, 6.2, 6.9, 8.0].enumerated().map { point($0.offset, $0.element) }
check(HealthHistory.notes(leaning).first?.text == "Bank 1 has been getting leaner over your last 8 trips (from about +1% to +8%).", "leaner note: \(HealthHistory.notes(leaning).first?.text ?? "none")")
check(HealthHistory.notes(leaning.reversed()) == HealthHistory.notes(leaning), "notes go by date")
check(HealthHistory.notes(Array(leaning.prefix(4))).isEmpty, "four trips are too few for a trend")
check(HealthHistory.notes(leaning.map { point(Int($0.date.timeIntervalSince1970 / 86_400), $0.health.trim1, km: 1) }).isEmpty && HealthHistory.notes(leaning.map { point(Int($0.date.timeIntervalSince1970 / 86_400), $0.health.trim1, sure: 0.5) }).isEmpty, "short or incomplete trips don't count")
check(HealthHistory.notes([2.0, 7, 1, 8, 2, 7, 1, 8].enumerated().map { point($0.offset, $0.element) }).map(\.tone) == [.steady], "scattered values aren't a trend")
check(HealthHistory.notes([9.0, 8, 6, 5, 4, 3].enumerated().map { point($0.offset, $0.element) }).first?.tone == .better, "moving back to normal is good news")
check(HealthHistory.notes([14.2, 14, 13.8, 13.6, 13.4, 13.1].enumerated().map { point($0.offset, 1, $0.element) }).contains { $0.text.hasPrefix("Charging voltage has been dropping over your last 6 trips") && $0.tone == .worse }, "charging voltage note")
check(HealthHistory.notes((0..<6).map { point($0, 1, codes: $0 > 2 ? ["P0171"] : []) }).contains { $0.text == "P0171 was there on 3 of your last 6 trips." }, "repeating code note")
do {
    var h = HealthAnalyzer(), v = Readings()
    v.numbers = ["speed": 60, "rpm": 2000, "coolant": 90, "load": 30, "stft1": 2, "ltft1": 4, "stft2": 0, "ltft2": -1, "volts": 14]; v.texts["fuelsys"] = "Closed loop"
    for i in 0..<3000 { h.ingest(v, at: Double(i)) }
    v.numbers["ltft1"] = 10; for i in 3000..<6000 { h.ingest(v, at: Double(i)) }
    let s = h.snapshot(FaultState())
    check(s.map { abs($0.trim1! - 9) < 0.1 && $0.trim2 == -1 && $0.volts == 14 && $0.stored == nil } == true, "averages cover the whole trip: \(s?.trim1 ?? 0)")
    var f = FaultState(); f.stored = ["P0171"]; f.scannedAt = Date()
    check(h.snapshot(f)?.stored == ["P0171"] && HealthAnalyzer().snapshot(f) == nil, "codes are kept with the trip, and an empty trip records nothing")
}

// The odometer counts each trip once, and only driving after the last certain reading.
do {
    let noon = Date(timeIntervalSince1970: 1_000_000), trip = UUID(), late = UUID()
    var o = Odometer(200_000, at: noon)
    check(!o.add(trip: UUID(), km: 30, ended: noon.addingTimeInterval(-60)) && o.reading == 200_000, "trips before the reading aren't added")
    check(o.add(trip: trip, km: 12.5, ended: noon.addingTimeInterval(600)) && !o.add(trip: trip, km: 12.5, ended: noon.addingTimeInterval(600)) && o.reading == 200_012.5, "a trip counts once")
    o = try JSONDecoder().decode(Odometer.self, from: JSONEncoder().encode(o))
    check(!o.add(trip: trip, km: 12.5, ended: noon.addingTimeInterval(600)), "and still once after a restart")
    o = Odometer(201_000, at: noon.addingTimeInterval(900), during: late, tripKm: 8)
    check(o.add(trip: late, km: 20, ended: noon.addingTimeInterval(1800)) && o.reading == 201_012 && !o.add(trip: trip, km: 12.5, ended: noon.addingTimeInterval(600)), "a reading typed mid-trip adds only the rest of it")
    o = Odometer(201_000, at: noon, during: late, tripKm: 8)
    check(!o.add(trip: late, km: 7.5, ended: noon.addingTimeInterval(5)) && o.reading == 201_000, "a trip never takes kilometres off")

    let now = noon, d = ServiceReminder.due(odometer: 209_700, serviced: ["oil": 200_000, "air": 200_000, "cabin": 189_000], told: [:], now: now)
    check(d.map(\.id) == ["cabin", "oil"] && d.map(\.left) == [-700, 300], "service due within 500 km or overdue")
    check(ServiceReminder.due(odometer: 209_700, serviced: ["oil": 200_000], told: ["oil": now.addingTimeInterval(-80_000)], now: now).isEmpty && ServiceReminder.due(odometer: 209_700, serviced: ["oil": 200_000], told: ["oil": now.addingTimeInterval(-90_000)], now: now).count == 1, "at most once a day")
    check(ServiceReminder.due(odometer: 900_000, serviced: [:], told: [:]).isEmpty && ServiceReminder.due(odometer: nil, serviced: ["oil": 1], told: [:]).isEmpty, "nothing without a recorded service or an odometer")
    check(ServiceReminder.text(d)?.title == "2 service items need attention" && ServiceReminder.text([d[1]])?.detail == "Due in 300 km, going by your estimated odometer.", "service wording")
}

// Heat: ease off at once, pick up again only after staying cooler.
do {
    var h = HeatRule(); let t = Date(timeIntervalSince1970: 0)
    func at(_ s: Double) -> Date { t.addingTimeInterval(s) }
    check(!h.update(hot: false, at: at(0)) && !h.calm, "a cool phone changes nothing")
    check(h.update(hot: true, at: at(1)) && h.calm && !h.update(hot: true, at: at(2)), "hot is noticed once")
    check(!h.update(hot: false, at: at(10)) && !h.update(hot: false, at: at(35)) && h.calm, "not straight back to normal")
    check(!h.update(hot: true, at: at(36)) && !h.update(hot: false, at: at(37)) && !h.update(hot: false, at: at(60)), "heating up again starts the wait over, without a second notice")
    check(h.update(hot: false, at: at(68)) && !h.calm, "normal after half a minute cooler")
}

// Connecting by itself.
func starts(automatic: Bool = true, remembered: Bool = true, onPurpose: Bool = false, demo: Bool = false, busy: Bool = false) -> Bool { ConnectRule.shouldStart(automatic: automatic, remembered: remembered, onPurpose: onPurpose, demo: demo, busy: busy) }
check(starts() && !starts(automatic: false) && !starts(remembered: false) && !starts(onPurpose: true) && !starts(demo: true) && !starts(busy: true), "connects by itself only when it should")
check(ConnectRule.isCarAudio("207FM") && ConnectRule.isCarAudio(" 207 fm") && !ConnectRule.isCarAudio("IOS-Vlink") && !ConnectRule.isCarAudio(nil), "the car's Bluetooth audio is never the adapter")
check(ConnectRule.isNewDrive(away: nil) && ConnectRule.isNewDrive(away: 3600) && !ConnectRule.isNewDrive(away: 60), "music starts once a drive, not each time the app comes back")

// Recordings and what's exported from them.
do {
    func line(_ t: Double, _ n: [String: Double], _ change: (inout RecordLine) -> Void = { _ in }) -> RecordLine { var l = RecordLine(t); l.n = n; change(&l); return l }
    var lines = [RecordLine(1_000_000)]; lines[0].car = CarDetails(vin: "TEST", demo: false)
    for i in 1...40 { lines.append(line(1_000_000 + Double(i), i % 9 == 0 ? ["rpm": 800, "coolant": 80 + Double(i)] : ["rpm": 800 + Double(i)]) { $0.la = -33.5; $0.lo = 151.25 }) }
    var codes = RecordLine(1_000_010); codes.codes = FaultState(stored: ["P0171"], scannedAt: Date()); lines.insert(codes, at: 10)
    var cleared = RecordLine(1_000_041); cleared.event = "Codes cleared"; lines.append(cleared)
    var after = RecordLine(1_000_042); after.codes = FaultState(scannedAt: Date()); after.s = ["fuelsys": "Closed loop"]; lines.append(after)
    let data = RecordLog.encode(lines), back = RecordLog.decode(data)
    check(back.count == lines.count && back[5].n == lines[5].n && back[10].codes?.stored == ["P0171"], "a log reads back as written")
    check(RecordLog.decode(data.dropLast(20)).count == lines.count - 1, "a cut-off log only loses its last line")
    let r = Recording.index(back, id: UUID())!
    check(r.rows == 40 && r.stats["rpm"]?.count == 40 && r.stats["coolant"].map { $0.count == 4 && $0.min == 89 && $0.last == 116 } == true && r.engineSeconds == 39, "lowest, highest and last values")
    check(r.seen == ["P0171"] && r.faults.stored.isEmpty && r.events.map(\.text) == ["Codes cleared"], "codes cleared later are still on record")
    check(r.title == "Engine running, parked", "a session without driving is kept")
    check(Recording.index([RecordLine(5), RecordLine(9)], id: UUID()) == nil, "an empty session isn't")
    let csv = RecordExport.readings(back, location: false).components(separatedBy: "\r\n")
    check(csv[0] == "Time,Seconds,Fuel system status,Coolant temperature (°C),Engine speed (rpm),Event", "readings header: \(csv[0])")
    check(csv.count == 44 && csv[1].hasSuffix(",1.0,,,801.0,") && csv[9].hasSuffix(",9.0,,89.0,800.0,"), "a cell is filled only when that reading was taken: \(csv[1])")
    check(!csv.joined().contains("151.25") && RecordExport.readings(back, location: true).contains("-33.50000,151.25000"), "location only when asked for")
    check(RecordExport.codes([r]).contains("P0171,\"seen earlier, gone at the end\",System too lean (Bank 1)"), "code list")
    let sum = RecordExport.summary([r]).components(separatedBy: "\r\n").map { $0.components(separatedBy: ",").count }
    check(sum[0] == 24 && sum[1] == 25, "one line for each session: \(sum)")   // The title has a comma of its own, inside quotes.
    let html = RecordExport.html([r])
    check(html.contains("P0171") && html.contains("VIN TEST") && html.contains("Coolant temperature") && !html.contains("151.25"), "report")
    check(RecordExport.field("a \"b\", c") == "\"a \"\"b\"\", c\"", "CSV quoting")
    check(RecordExport.titled("Ratio (λ)", "λ") == "Ratio (λ)" && RecordExport.titled("Speed", "km/h") == "Speed (km/h)", "units once")
    var used = Set<String>(); check([RecordExport.name("x", "csv", used: &used), RecordExport.name("x", "csv", used: &used)] == ["x.csv", "x (2).csv"], "no two files share a name")
}

// Staying on a route, and noticing when the car isn't.
do {
    let o = CLLocationCoordinate2D(latitude: -33.86, longitude: 151.2)
    func at(_ east: Double, _ north: Double) -> CLLocationCoordinate2D { RouteTracker.offset(RouteTracker.offset(o, metres: north, bearing: 0), metres: east, bearing: 90) }
    /// Drives through the corners at a steady speed, one position a second, each a few metres out.
    func drive(_ f: inout RouteFollower, _ corners: [CLLocationCoordinate2D], speed: Double = 16, noise: Double = 6, accuracy: Double = 6) -> [RouteFollower.Status] {
        let line = RouteTracker(points: corners); var out: [RouteFollower.Status] = []; var s = 0.0, i = 0
        while s < line.total { let p = line.position(at: s)!; _ = f.update(RouteTracker.offset(p.coordinate, metres: noise, bearing: Double(i * 77 % 360)), accuracy: accuracy, course: p.bearing, speed: speed, at: Double(i)); out.append(f.status); s += speed; i += 1 }
        return out
    }
    let ell = [at(0, 0), at(0, 500), at(500, 500)]
    var f = RouteFollower(points: ell)
    check(Set(drive(&f, ell)).subtracting([.on, .unsure]).isEmpty && f.status == .on && f.along > 950, "taking the turn stays on the route")
    f = RouteFollower(points: ell)
    let missed = drive(&f, [at(0, 0), at(0, 900)]), noticed = missed.firstIndex(of: .off) ?? 999
    check(noticed * 16 > 500 && noticed * 16 <= 500 + 16 * 5, "a missed turn is noticed within 5 seconds: \(noticed * 16 - 500) m past it")
    f = RouteFollower(points: ell)
    let wrong = drive(&f, [at(0, 0), at(0, 500), at(-300, 500)]), away = wrong.firstIndex(of: .off) ?? 999
    check(away * 16 > 500 && away * 16 <= 500 + 16 * 5, "turning the wrong way too: \(away * 16 - 500) m")
    f = RouteFollower(points: ell); _ = drive(&f, [at(0, 0), at(0, 300)])
    let back = drive(&f, [at(0, 300), at(0, 0)]); check((back.firstIndex(of: .off) ?? 99) <= 6, "going back along the route is noticed")
    f = RouteFollower(points: ell)
    check(!drive(&f, [at(0, 0), at(0, 400)], noise: 45, accuracy: 70).contains(.off), "poor GPS alone doesn't change the route")
    f = RouteFollower(points: ell); _ = drive(&f, [at(0, 0), at(0, 480)])
    _ = f.update(at(0, 520), accuracy: 5, course: 0, speed: 3, at: 99); _ = f.update(at(10, 510), accuracy: 5, course: 90, speed: 5, at: 100)
    check(f.status == .on, "a wide turn isn't a missed one")

    // Around the block: the second street runs 60 m from the first.
    let block = [at(0, 0), at(0, 400), at(60, 400), at(60, 0)]
    f = RouteFollower(points: block); _ = drive(&f, [at(0, 0), at(0, 200)], noise: 20)
    check(f.status == .on && f.along < 260, "the next street over isn't mistaken for this one: \(f.along)")

    // A new route that starts behind the car, and one that starts up the road.
    f = RouteFollower(points: [at(0, 0), at(0, -500)], turnsAround: true)
    _ = drive(&f, [at(0, 10), at(0, 60)]); check(f.status == .joining, "turning around gets some time")
    _ = drive(&f, [at(0, 60), at(0, -200)]); check(f.status == .on, "and is noticed when it's done")
    f = RouteFollower(points: [at(0, 100), at(0, 600)])
    let join = drive(&f, [at(0, 0), at(0, 300)]); check(join.first == .joining && join.last == .on && !join.contains(.off), "joins a route that starts further on")
    f = RouteFollower(points: [at(0, 100), at(0, 600)]); check(drive(&f, [at(0, 0), at(0, -200)]).last == .off, "driving away from its start isn't joining")

    // Starts up the road, turns around there and comes back along the other side, 12 m away.
    let median = [at(0, 180), at(0, 400), at(12, 400), at(12, -400)]
    f = RouteFollower(points: median)
    let up = drive(&f, [at(0, 0), at(0, 390)], speed: 10, noise: 2)
    check(up.first == .joining && up.last == .on && !up.contains(.off) && abs(f.along - 200) < 25, "the way back isn't mistaken for the way there: \(f.along)")
    check(!drive(&f, [at(0, 390), at(0, 400), at(12, 400), at(12, 0)], speed: 10, noise: 2).contains(.off) && f.along > 580, "and it follows the turn: \(f.along)")
    f = RouteFollower(points: ell); check(drive(&f, [at(200, 400), at(200, 500), at(480, 500)]).last == .on && f.along > 900, "joins part-way along, as from a car park: \(f.along)")

    // A tunnel: no positions for 300 m, then out the other side.
    f = RouteFollower(points: [at(0, 0), at(0, 1000)]); _ = drive(&f, [at(0, 0), at(0, 320)])
    for _ in 0..<15 { _ = f.coast(20) }
    check(abs(f.along - 620) < 25, "carries on through a tunnel: \(f.along)")
    _ = f.update(at(0, 660), accuracy: 10, course: 0, speed: 20, at: 200); check(f.status == .on && abs(f.along - 660) < 5, "and finds its place after it")
    for _ in 0..<100 { _ = f.coast(20) }; check(f.along < 945, "but never arrives by guessing")

    check(RouteChoice.needsTurn(start: 180, course: 10, speed: 10) && !RouteChoice.needsTurn(start: 90, course: 10, speed: 10) && !RouteChoice.needsTurn(start: 180, course: 10, speed: 1), "knows when a route starts behind")
    check(RouteChoice.cost(seconds: 600, needsTurn: true) > RouteChoice.cost(seconds: 700, needsTurn: false) && RouteChoice.cost(seconds: 600, needsTurn: true) < RouteChoice.cost(seconds: 800, needsTurn: false), "turns around only when it's worth it")
    check(RouteChoice.isFaster(1000, than: 1200) && !RouteChoice.isFaster(1100, than: 1200) && !RouteChoice.isFaster(3450, than: 3600), "only a clear saving is mentioned")
    let whole = RouteTracker(points: ell)
    check(RouteChoice.same([at(0, 100), at(0, 500), at(500, 500)], as: whole) && !RouteChoice.same([at(0, 100), at(400, 100), at(500, 500)], as: whole), "tells routes apart")
    check(RouteTracker.turn(350, 10) == 20 && "Turn left".lowercasedFirst == "turn left", "small helpers")
}

// Driving quality: made-up drives through the same streets, driven well and badly.
do {
    /// `laps` of: pull away to 60, cruise, stop. Accelerations in m/s², one reading every half second.
    func city(_ push: Double, _ brake: Double, laps: Int = 12, pumping: Bool = false, coolant: Double = 90, limit: Double = 110, hardLast: Double? = nil) -> TripSummary {
        var d = DriveAnalyzer(), v = Readings(), t = 1_000_000.0; d.speedLimit = limit
        func go(_ speed: Double, _ rpm: Double, _ load: Double, _ pedal: Double) { v.numbers = ["speed": speed.rounded(), "rpm": rpm, "load": load, "coolant": coolant, "throttle": pedal, "maf": 10]; _ = d.ingest(v, at: t); t += 0.5 }
        for lap in 0..<laps {
            var s = 0.0
            while s < 60 { s = min(60, s + push * 1.8); go(s, push > 2.5 ? 3600 : 2100, push > 2.5 ? 85 : 50, push > 2.5 ? 60 : 30) }
            for i in 0..<60 { if pumping { s += i % 8 < 4 ? 2 : -2 }; go(s, 1700, 30, 18) }
            let b = lap == laps - 1 ? hardLast ?? brake : brake
            while s > 0 { s = max(0, s - b * 1.8); go(s, 900, 15, 14) }
            for _ in 0..<20 { go(0, 700, 20, 14) }
        }
        return d.trip
    }
    let good = city(1, 1.1), bad = city(3.3, 4.2), once = city(1, 1.1, hardLast: 4.2)
    check(good.score >= 93, "a gentle drive scores high: \(good.score)")
    check(bad.score <= 55 && (bad.quality?.score(.braking) ?? 100) < 35, "a rough one scores low: \(bad.score)")
    check((once.quality?.score(.braking) ?? 0) >= 65 && once.score < good.score, "one hard stop costs a little: \(once.quality?.score(.braking) ?? 0)")
    check(good.quality?.toWorkOn == nil && bad.quality?.toWorkOn == .braking, "says what to work on")
    let firm = city(2.4, 2.9)
    check(firm.km > 1 && !firm.praise.contains { $0.contains("braking") || $0.contains("Progressive") } && good.praise.contains { $0.contains("well-anticipated") }, "praise agrees with the scores: \(firm.praise)")
    check((city(1, 1.1, pumping: true).quality?.score(.smoothness) ?? 100) < 60 && (good.quality?.score(.smoothness) ?? 0) >= 85, "pumping the pedal shows")
    check((city(3.3, 1.4, coolant: 40).quality?.score(.engine) ?? 100) < 70 && good.quality?.score(.engine) == 100, "pushing a cold engine shows")
    check((city(1, 1.1, limit: 50).quality?.score(.speed) ?? 100) < 50 && good.quality?.score(.speed) == 100, "so does going over the set speed")
    check(city(3.3, 4.2, laps: 1).quality?.overall == nil || city(3.3, 4.2, laps: 1).score > bad.score, "a short trip isn't judged as harshly")
    check(good.quality?.score(.cornering) == nil && good.quality?.fact(.braking).hasPrefix("100% of your slowing down was gentle") == true, "facts: \(good.quality?.fact(.braking) ?? "")")

    /// Round and round at a steady speed: sideways pull is speed squared over radius.
    func bends(_ side: Double) -> (TripSummary, Int) {
        var d = DriveAnalyzer(), v = Readings(), fired = 0; v.numbers = ["speed": 43, "rpm": 1800, "load": 30]
        for i in 0..<90 { let t = 1_000_000 + Double(i); _ = d.ingest(v, at: t); fired += d.bend(course: (Double(i) * side / 12 * 180 / .pi).truncatingRemainder(dividingBy: 360), speed: 12, at: t).count }
        return (d.trip, fired)
    }
    let soft = bends(2), fast = bends(4.8)
    check(soft.0.quality?.score(.cornering) == 100 && soft.1 == 0 && abs((soft.0.quality?.hardestCorner ?? 0) - 2) < 0.1, "easy bends")
    check((fast.0.quality?.score(.cornering) ?? 100) < 20 && fast.1 > 0 && fast.0.counts["harshCorner"] == fast.1, "fast bends")
    let old = #"{"start":700000000,"end":700000600,"km":5,"litres":0.6,"movingSeconds":500,"idleSeconds":100,"ecoSeconds":300,"maxSpeed":80,"maxRPM":3000,"counts":{"harshBrake":2}}"#
    let kept = try JSONDecoder().decode(TripSummary.self, from: Data(old.utf8))
    check(kept.quality == nil && kept.score == 90, "older trips keep their score: \(kept.score)")
    check(try JSONDecoder().decode(TripSummary.self, from: JSONEncoder().encode(bad)) == bad, "the detail is saved with the trip")
}

// Fuel: receipts laid out the way the big chains print them.
let syd = TimeZone(identifier: "Australia/Sydney")!
let today = FuelCheck.formatter("yyyy-MM-dd HH:mm").date(from: "2026-12-26 18:00")!
func receipt(_ name: String, _ rows: [String], _ l: Double?, _ t: Double?, _ f: FuelKind?, _ when: String?, _ st: String?, checked: Bool = true) {
    let d = ReceiptParser.parse(rows, now: today, zone: syd)
    let got = d.date.map { FuelCheck.formatter("yyyy-MM-dd HH:mm").string(from: $0) }
    check(d.litres == l && d.total == t && d.fuel == f && got == when && d.station == st && d.checked == checked, "receipt \(name): \(d.litres ?? -1) L $\(d.total ?? -1) \(d.fuel?.name ?? "-") \(got ?? "-") \(d.station ?? "-") \(d.checked)")
}
receipt("BP", ["BP Artarmon", "ABN 12 345 678 901", "TAX INVOICE", "24/12/2026 14:05", "PUMP 04 ULP 91", "45.23 L @ 189.9 c/L $85.89", "TOTAL $85.89", "GST INCLUDED 7.81"], 45.23, 85.89, .u91, "2026-12-24 14:05", "BP Artarmon")
receipt("Ampol with a discount", ["AMPOL", "Tax Invoice", "Date: 02-12-26 07:41 AM", "Premium 98", "40.00L @ $2.099/L", "$83.96", "Discount 4c/L -$1.60", "Total $82.36", "VISA 82.36"], 40, 82.36, .p98, "2026-12-02 07:41", "Ampol")
receipt("7-Eleven with a coffee", ["7-ELEVEN 2231", "12 NOV 2026 6:15PM", "E10 32.15 @ 1.769 56.87", "Coffee 2.00", "TOTAL 58.87"], 32.15, 56.87, .e10, "2026-11-12 18:15", "7-Eleven")
receipt("Costco", ["COSTCO WHOLESALE", "2026-10-03 11:20:09", "Pump 7", "Product Unleaded", "Litres 50.123", "Price/L $1.659", "Fuel Sale $83.15", "Total $83.15"], 50.123, 83.15, .u91, "2026-10-03 11:20", "Costco Wholesale")
receipt("Shell, columns apart", ["Reddy Express", "Lane Cove", "15/11/26 20:10", "V-Power", "Volume 38.50 LTR", "Unit Price 209.9", "Amount", "$80.81"], 38.5, 80.81, .p98, "2026-11-15 20:10", "Reddy Express")
receipt("misread letters", ["UNITED", "1/12/2026", "ULP 91", "3O.OO L @ 18O.O c/L", "$54.OO"], 30, 54, .u91, "2026-12-01 12:00", "United")
receipt("no price per litre", ["METRO PETROLEUM", "ULP 41.10 L", "TOTAL $74.80"], 41.1, 74.8, .u91, nil, "Metro Petroleum", checked: false)
receipt("not a receipt", ["Hello there", "Page 3 of 9"], nil, nil, nil, nil, "Hello There", checked: false)
check(ReceiptParser.rows([("85.89", 0.8, 0.501, 0.02), ("45.23 L", 0.1, 0.5, 0.02), ("TOTAL", 0.1, 0.55, 0.02)]) == ["45.23 L 85.89", "TOTAL"], "receipt columns join into rows")

var sydney = Calendar(identifier: .gregorian); sydney.timeZone = syd
func fill(_ d: String, _ l: Double, _ t: Double) -> FuelPurchase { FuelPurchase(date: FuelCheck.formatter("yyyy-MM-dd").date(from: d)!, station: "", fuel: nil, litres: l, total: t) }
let fills = [fill("2026-12-20", 40, 80), fill("2026-12-01", 50, 90), fill("2026-10-31", 30, 60), fill("2025-01-01", 10, 10)]
let months = FuelLedger.months(fills, count: 6, now: today, calendar: sydney)
check(months.map(\.total) == [0, 0, 0, 60, 0, 170] && months.last?.count == 2, "monthly totals \(months.map(\.total))")
check(FuelLedger.price(fills, at: fills[1].date.addingTimeInterval(9999)) == 1.8 && FuelLedger.price(fills, at: today) == 2 && FuelLedger.price(fills, at: .distantPast) == 1 && FuelLedger.price([], at: today) == nil, "a trip uses the fill-up before it")
check(FuelLedger.isRepeat(fill("2026-12-20", 40, 80), in: fills) && !FuelLedger.isRepeat(fill("2026-12-20", 41, 80), in: fills), "spots a receipt scanned twice")

let answer = #"{"stations":[{"brand":"BP","code":"1","name":"BP A","address":"1 A St","location":{"distance":1,"latitude":-33.87,"longitude":151.21}},{"brand":"Ampol","code":2,"name":"Ampol B","address":"2 B St","location":{"latitude":"-33.88","longitude":"151.20"}},{"brand":"Far","code":3,"name":"Far","address":"","location":{"latitude":-33.99,"longitude":151.2}}],"prices":[{"stationcode":"1","fueltype":"U91","price":199.9,"lastupdated":"26/12/2026 08:00:00"},{"stationcode":2,"fueltype":"U91","price":"181.9","lastupdated":"2026-12-26 09:30:00"},{"stationcode":3,"fueltype":"U91","price":150}]}"#
let servos = try FuelCheck.servos(Data(answer.utf8), latitude: -33.8737, longitude: 151.2069, within: 7000, fuel: .u91)
check(servos.map(\.id) == ["2", "1"] && servos[0].price == 181.9 && servos.allSatisfy { $0.updated != nil && $0.metres < 7000 }, "FuelCheck prices, cheapest first, within 7 km")
check((try? FuelCheck.servos(Data("oops".utf8), latitude: 0, longitude: 0, within: 1, fuel: .e10)) == nil, "a broken answer is an error")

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

// Speed zones and cameras, on made-up streets near the corner of a tile.
do {
    let o = CLLocationCoordinate2D(latitude: -33.899, longitude: 151.201)
    func at(_ east: Double, _ north: Double) -> CLLocationCoordinate2D { RouteTracker.offset(RouteTracker.offset(o, metres: north, bearing: 0), metres: east, bearing: 90) }
    func pack(_ lines: [(kind: UInt8, speed: Int, p: [CLLocationCoordinate2D])]) -> Data {
        func plain(_ n: Int) -> [UInt8] { var n = n, o: [UInt8] = []; while n > 127 { o.append(UInt8(n & 127 | 128)); n >>= 7 }; return o + [UInt8(n)] }
        func int(_ n: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8(n >> (8 * $0) & 255) } }
        func cell(_ c: CLLocationCoordinate2D) -> Int { Int((c.longitude - 140) / 0.05) * 1000 + Int((c.latitude + 38) / 0.05) }
        var tiles: [Int: [UInt8]] = [:]
        for l in lines {
            let k = cell(l.p[0]); var b = tiles[k] ?? []
            b.append(l.kind << 4 | UInt8(l.speed / 10)); if l.kind == 2 { b.append(0) }
            b += plain(l.p.count)
            var x = Int(((140 + Double(k / 1000) * 0.05) * 1e5).rounded()), y = Int(((-38 + Double(k % 1000) * 0.05) * 1e5).rounded())
            for c in l.p { let u = Int((c.longitude * 1e5).rounded()), v = Int((c.latitude * 1e5).rounded()); for d in [u - x, v - y] { b += plain(d >= 0 ? d * 2 : -d * 2 - 1) }; x = u; y = v }
            tiles[k] = b
        }
        let keys = tiles.keys.sorted(); var index: [UInt8] = [], body: [UInt8] = []
        for k in keys { index += int(k, 4) + int(body.count, 4); body += tiles[k]! }
        return Data(Array("KSZ1".utf8) + int(20270101, 4) + int(1, 2) + [480, 570, 870, 960].flatMap { int($0, 2) } + int(keys.count, 4) + index + int(body.count, 4) + body)
    }
    // North up a 60 road that becomes 80, across a 50 street, past a school, with a 100 motorway 22 m to the east.
    let data = pack([(1, 60, [at(0, -300), at(0, 500)]), (1, 80, [at(0, 500), at(0, 1400)]), (0, 50, [at(-300, 200), at(300, 200)]), (2, 40, [at(0, 50), at(0, 350)]), (1, 100, [at(22, -300), at(22, 1400)])])
    let zones = SpeedZones(data)!
    check(zones.date == 20270101 && zones.hours == [[480, 570, 870, 960]] && SpeedZones(Data("nope".utf8)) == nil && SpeedZones(data.prefix(40)) == nil, "reads the speed zone file")
    let iso = ISO8601DateFormatter(), sunday = iso.date(from: "2027-02-07T08:30:00+11:00")!, monday = iso.date(from: "2027-02-08T08:30:00+11:00")!
    func drive(_ day: Date, from: Double = -250, to: Double = 1000, east: Double = 3, v: Double = 15) -> [(Double, SpeedLimitFinder.Limit?)] {
        var f = SpeedLimitFinder(), out: [(Double, SpeedLimitFinder.Limit?)] = [], y = from, i = 0.0
        while y < to { out.append((y, f.update(at(east, y), accuracy: 8, course: 1, speed: v, at: day.addingTimeInterval(i), zones: zones))); y += v; i += 1 }
        return out
    }
    let sun = drive(sunday)
    check(sun.filter { $0.0 < 480 }.allSatisfy { $0.1 == .init(kmh: 60) }, "60, whatever crosses it or runs beside it")
    check(sun.filter { $0.0 > 560 }.allSatisfy { $0.1 == .init(kmh: 80) }, "then 80, within a few seconds of the sign")
    let mon = drive(monday)
    check(mon.contains { $0.0 > 80 && $0.0 < 320 && $0.1 == .init(kmh: 40, school: true) } && mon.filter { $0.0 > 380 && $0.0 < 480 }.allSatisfy { $0.1?.kmh == 60 }, "40 past the school in school hours only")
    check(drive(sunday, east: 20, v: 28).last?.1?.kmh == 100, "the motorway beside it is 100")
    var f = SpeedLimitFinder(); _ = f.update(at(0, 0), accuracy: 8, course: 0, speed: 15, at: sunday, zones: zones)
    check(f.update(at(0, 5), accuracy: 8, course: nil, speed: 0, at: sunday, zones: zones)?.kmh == 60, "stopped, it stays")
    for i in 0..<6 { _ = f.update(at(600, Double(i) * 15), accuracy: 8, course: 0, speed: 15, at: sunday, zones: zones) }
    check(f.limit == nil, "off the known roads it says nothing")

    // A motorway the data only knows by the 50 around it, and a sign that can change on top of a fixed one.
    let gaps = SpeedZones(pack([(0, 50, [at(0, 0), at(0, 1400)]), (1, 60, [at(600, 0), at(600, 1400)]), (5, 60, [at(602, 300), at(602, 900)]), (4, 10, [at(606, 0), at(606, 1400)])]))!
    func along(_ east: Double, _ v: Double) -> [SpeedLimitFinder.Limit?] {
        var f = SpeedLimitFinder()
        return (0..<Int(1300 / v)).map { f.update(at(east, Double($0) * v), accuracy: 8, course: 0, speed: v, at: sunday, zones: gaps) }
    }
    check(along(0, 22).dropFirst(5).allSatisfy { $0 == nil } && along(0, 15).allSatisfy { $0?.kmh == 50 }, "doubts a usual 50 when the traffic is doing 80, not 54")
    let signs = along(604, 15)
    check(signs.allSatisfy { $0?.kmh == 60 } && zip(signs, signs.dropFirst()).filter { $0 != $1 }.count == 2, "a shared path isn't the road, and a changing sign doesn't flicker")

    let after = SpeedZones(pack([(4, 10, [at(0, 0), at(0, 400)]), (0, 50, [at(0, 400), at(0, 1400)])]))!
    var g = SpeedLimitFinder(); let seen = (0..<80).map { g.update(at(0, Double($0) * 13), accuracy: 8, course: 0, speed: 13, at: sunday, zones: after)?.kmh }
    check(seen[20] == nil && seen[40] == 50, "the doubt ends with the next limit")

    func on(_ s: String) -> Bool { SchoolDays.isOn(iso.date(from: s)!, hours: [480, 570, 870, 960]) }
    check(on("2027-02-08T09:29:00+11:00") && !on("2027-02-08T09:30:00+11:00") && on("2027-07-19T15:00:00+10:00") && on("2027-12-20T15:59:00+11:00"), "school hours, teachers' days included")
    check(!on("2027-01-04T08:30:00+11:00") && !on("2027-06-14T08:30:00+10:00") && !on("2027-04-15T08:30:00+10:00") && !on("2027-03-29T08:30:00+11:00"), "not in holidays")

    let cam = SpeedCamera(la: at(12, 900).latitude, lo: at(12, 900).longitude, red: false, school: false, road: "", place: ""), side = SpeedCamera(la: at(300, 500).latitude, lo: at(300, 500).longitude, red: true, school: false, road: "", place: "")
    func pass(_ from: Double, _ to: Double, route: Bool = false) -> (times: Int, first: Double, last: Double) {
        var w = CameraWatch(), n = 0, first = 0.0, last = 0.0, y = from, t = 0.0
        while from < to ? y < to : y > to {
            let p = y
            if w.update(at(0, y), course: from < to ? 0 : 180, speed: 17, at: t, cameras: [cam, side], along: { route ? ($0 == cam ? 900 - p : .infinity) : nil }) != nil { n += 1; first = abs(900 - y) }
            if w.ahead != nil { last = y }
            y += from < to ? 17 : -17; t += 1
        }
        return (n, first, last)
    }
    let a = pass(0, 1500), b = pass(0, 1500, route: true)
    check(a.times == 1 && a.first > 270 && a.first < 320 && a.last > 850 && a.last < 960, "warns once, about 300 m before a camera at 60: \(a)")
    check(b.times == 1 && b.last < 960, "the same along a route: \(b)")
    var w = CameraWatch(); let lights = SpeedCamera(la: at(10, 300).latitude, lo: at(10, 300).longitude, red: true, school: false, road: "", place: "")
    check(w.update(at(0, 0), course: 0, speed: 28, at: 0, cameras: [lights], limit: 110, along: { _ in nil }) == nil && w.update(at(0, 0), course: 0, speed: 20, at: 1, cameras: [lights], limit: 60, along: { _ in nil }) == lights, "a motorway has no traffic lights")
    check(pass(850, 0).times == 0, "not when driving away from it")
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
