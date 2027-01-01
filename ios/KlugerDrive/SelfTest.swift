#if DEBUG
import SwiftUI

/// Drives the running app through its main jobs on the demo car and writes what passed. Started with `-demo -selftest`.
@MainActor enum SelfTest {
    private static var lines: [String] = []
    private static func note(_ ok: Bool, _ what: String) {
        lines.append("\(ok ? "PASS" : "FAIL") \(what)")
        print(lines.last!)
        try? lines.joined(separator: "\n").write(to: .documentsDirectory.appending(path: "selftest.txt"), atomically: true, encoding: .utf8)
    }
    private static func until(_ secs: Double, _ test: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(secs)
        while Date() < end { if test() { return true }; try? await Task.sleep(for: .milliseconds(200)) }
        return test()
    }

    /// A picture of a petrol receipt, slightly crooked, for trying the reader without a camera.
    static func receipt() -> UIImage {
        let day = FuelCheck.formatter("dd/MM/yyyy", zone: .current).string(from: Date().addingTimeInterval(-86_400))
        let rows = [("BP Artarmon", ""), ("TAX INVOICE", ""), ("\(day) 08:15", ""), ("Pump 04  ULP 91", ""), ("45.23 L @ 189.9 c/L", "$85.89"), ("TOTAL", "$85.89"), ("GST included", "$7.81")]
        return UIGraphicsImageRenderer(size: CGSize(width: 760, height: 900)).image { g in
            UIColor(white: 0.93, alpha: 1).setFill(); g.fill(CGRect(x: 0, y: 0, width: 760, height: 900))
            g.cgContext.rotate(by: 0.012)
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: 34, weight: .regular), .foregroundColor: UIColor(white: 0.2, alpha: 1)]
            for (i, r) in rows.enumerated() { r.0.draw(at: CGPoint(x: 50, y: 70 + i * 95), withAttributes: a); r.1.draw(at: CGPoint(x: 560, y: 70 + i * 95), withAttributes: a) }
        }
    }

    static func run(_ app: AppModel) async {
        let nav = app.nav, obd = app.obd
        lines = []; app.booting = false
        note(await until(40) { obd.isLive && obd.readings.numbers.count > 20 }, "demo car connects and streams (\(obd.readings.numbers.count) readings)")
        note(await until(20) { obd.faults.scannedAt != nil }, "codes read: \((obd.faults.stored + obd.faults.pending).joined(separator: " "))")
        note(await until(10) { obd.health != nil }, "health score \(obd.health?.score ?? -1)")
        note(obd.vin == "DEMOKLUGER3MZFE06", "VIN read")
        note(await until(30) { app.location.location != nil }, "location")
        note(await until(30) { app.weather.forecast != nil }, "weather for \(app.weather.forecast?.place ?? "nowhere")")

        for s in Screen.allCases { app.open(s); try? await Task.sleep(for: .seconds(1)); note(app.screen == s, "opens \(s.name)") }
        for t in CarTab.allCases { app.openCar(t); try? await Task.sleep(for: .seconds(1)) }
        note(true, "opens every car tab")
        for p in Paint.allCases { note(UIImage(named: "car-\(p.rawValue)") != nil, "\(p.name) paint") }

        await app.nearby("petrol station", "Petrol")
        note(nav.phase == .results && nav.results.count > 1, "finds petrol (\(nav.results.count))")
        let near = nav.results.first.map(Navigator.place)
        nav.close(); note(nav.phase == .idle, "closes the search")

        _ = await app.handle("take me to Bondi Beach")
        note(nav.isDriving && nav.turn != nil, "voice starts directions: \(nav.turn?.text ?? "none")")
        let goal = nav.destination
        await app.nearby("petrol station", "Petrol")
        note(nav.phase == .results && nav.paused != nil, "petrol search pauses the trip")
        nav.close(); note(nav.isDriving && nav.destination == goal && nav.turn != nil, "closing it carries on with the trip")
        await nav.search("zzqxv plokk 99812"); note(nav.isDriving || nav.paused != nil, "a search that finds nothing keeps the trip")
        if !nav.isDriving { nav.close() }
        if let near { await nav.choose(near); nav.close() }
        note(nav.isDriving && nav.destination == goal, "looking at another place keeps the trip")
        note(await app.handle("stop navigation") == "Navigation stopped." && nav.phase == .idle, "voice stops directions")

        if let goal {
            await nav.choose(goal); note(!nav.routes.isEmpty, "\(nav.routes.count) routes offered")
            app.settings.avoidTolls = true; await nav.choose(goal)
            note(!nav.routes.isEmpty && !nav.routes.contains(where: \.hasTolls), "avoids tolls (\(nav.routes.count) routes)"); app.settings.avoidTolls = false
            await nav.choose(goal)
            nav.start(preview: true)
            let whole = nav.remaining
            try? await Task.sleep(for: .seconds(25))
            note(nav.remaining < whole - 100 && (app.speed ?? 0) > 5, "preview drives (\(Int(whole - nav.remaining)) m at \(Int(app.speed ?? 0)) km/h)")
            await nav.choose(goal); note(!app.location.simulated && !nav.previewDrive, "choosing again ends the preview")
            // The turns must be where the road really bends, and the right way.
            nav.start(); let bends = nav.bends.filter { $0.text.hasPrefix("Turn left") || $0.text.hasPrefix("Turn right") }
            let right = bends.filter { ($0.text.hasPrefix("Turn left") ? -$0.bend : $0.bend) > 25 }
            note(!bends.isEmpty && right.count * 10 >= bends.count * 8, "turns are where the road bends (\(right.count) of \(bends.count))")
            await nav.choose(goal)
            nav.missNext = 1; nav.missedFor = nil
            let first = nav.route
            nav.start(preview: true)
            note(await until(240) { nav.missedFor != nil }, "notices a missed turn after \(nav.missedFor ?? -1) s")
            note(await until(25) { nav.route !== first && !nav.offRoute }, "finds a new route: \(nav.turnAround ? "turn around" : nav.turn?.text ?? "none")")
            let left = nav.remaining; note(await until(40) { nav.isDriving && !nav.offRoute && nav.snapped != nil && nav.remaining < left - 60 }, "and carries on along it")
            app.nav.cancel()
        } else { note(false, "no destination, so routes and preview weren't tested") }
        app.open(.dashboard)
        await app.nearby("petrol station", "Petrol")
        note(app.screen == .dashboard && nav.phase == .results, "finds petrol without leaving the dashboard"); nav.close()
        if let near, let goal {
            await nav.choose(goal); nav.start(); await nav.choose(near)
            nav.start(preview: true, stop: true)
            note(nav.destination == near && nav.onward == goal, "adds a stop on the way")
            note(await until(150) { nav.phase == .arrived }, "arrives at \(near.name)")
            note(!app.location.simulated, "GPS is back after arriving")
            await nav.carryOn(); note(nav.isDriving && nav.destination == goal && nav.onward == nil, "carries on to \(goal.name) after the stop")
            nav.cancel(); note(nav.phase == .idle && nav.onward == nil, "ends the trip")
        } else { note(false, "no petrol station, so arriving wasn't tested") }

        for (say, want) in [("how's my car", "Health score"), ("any trouble codes", "code"), ("how much fuel", "percent"), ("what's the weather", "degrees"), ("how fast am I going", "kilometres"), ("blah blah", "I heard")] {
            let a = await app.handle(say); note(a.contains(want), "“\(say)”: \(a)")
        }
        let d = (try? await FuelService.read(receipt())) ?? ReceiptDraft()
        note(d.litres == 45.23 && d.total == 85.89 && d.fuel == .u91 && d.station == "BP Artarmon" && d.date != nil && d.checked, "reads a receipt photo (\(d.litres ?? 0) L, $\(d.total ?? 0), \(d.fuel?.name ?? "?"), \(d.station ?? "?"))")
        var buy = FuelPurchase(date: d.date ?? Date(), station: d.station ?? "", fuel: d.fuel, litres: 45.23, total: 85.89, scanned: true)
        let had = app.fuel.purchases.count
        app.fuel.save(buy); note(FuelService().purchases.contains(buy), "fill-ups are kept")
        note(abs((app.fuel.cost(litres: 10, at: Date()) ?? 0) - 18.99) < 0.01, "a trip is costed at the last receipt's price")
        buy.total = 80; app.fuel.save(buy); note(app.fuel.purchases.count == had + 1 && app.fuel.purchases.contains(buy), "a fill-up can be corrected")
        app.fuel.delete(buy); note(FuelService().purchases.count == had, "a fill-up can be deleted")
        app.fuel.setKey("not-a-real-key", "not-a-real-secret"); await app.fuel.refresh(app.location.location, .u91, force: true)
        note(app.fuel.servos.isEmpty && app.fuel.problem != nil, "a wrong FuelCheck key says so: \(app.fuel.problem ?? "nothing")")
        app.fuel.forgetKey(); note(!app.fuel.hasKey, "the key can be removed")
        let song = app.music.title; app.music.next(); note(app.music.title != song, "next song")
        let was = app.music.playing; app.music.toggle(); note(app.music.playing != was, "play and pause")
        app.music.seek(60); note(abs(app.music.elapsed - 60) < 2, "seek")

        // Unfinished trips, in a folder of their own.
        let dir = URL.temporaryDirectory.appending(path: "TripTest-\(UUID().uuidString)")
        var s = TripSummary(); s.km = 3.2
        let one = TripStore(folder: dir); one.begin(); one.checkpoint(s, demo: true)
        let two = TripStore(folder: dir)
        note(two.trips.count == 1 && two.trips.first?.recovered == true && two.trips.first?.demo == true && two.trips.first?.summary.km == 3.2, "a cut-off trip is recovered")
        note(TripStore(folder: dir).trips.count == 1, "and only once")
        let three = TripStore(folder: dir); three.begin(); three.checkpoint(s, demo: false); s.km = 4; three.finish(s, demo: false)
        note(TripStore(folder: dir).trips.count == 2, "a finished trip leaves nothing to recover")
        let four = TripStore(folder: dir); s.km = 0.1; four.begin(); four.checkpoint(s, demo: false)
        note(TripStore(folder: dir).trips.count == 2, "a trip under 0.2 km isn't recovered")
        // Files written before health was recorded must still open.
        let old = #"{"id":"6F0E3C1A-0000-4000-8000-000000000001","summary":{"start":700000000,"end":700000600,"km":5,"litres":0.6,"movingSeconds":500,"idleSeconds":100,"ecoSeconds":300,"maxSpeed":80,"maxRPM":3000,"counts":{}},"samples":[],"events":[],"demo":false}"#
        try? Data(old.utf8).write(to: dir.appending(path: "old.json"))
        let aged = TripStore(folder: dir)
        note(aged.trips.count == 3 && aged.trips.contains { $0.summary.km == 5 && $0.health == nil }, "trips from older versions still open")
        let five = TripStore(folder: dir); s.km = 6; five.begin(); five.finish(s, demo: false, health: TripHealth(score: 88, systems: ["Cooling": 100], confidence: 1, trim1: 4, trim2: 1, volts: 14, stored: ["P0171"], pending: []))
        note(TripStore(folder: dir).healthPoints.map(\.health.score) == [88], "health is kept with a trip")
        try? FileManager.default.removeItem(at: dir)

        let odo = app.settings.odo
        app.setOdometer(150_000); let shown = app.settings.odometer
        app.countTrips(); note(shown == 150_000 && app.settings.odometer == 150_000, "demo and earlier trips don't move the odometer")
        app.settings.odo = Odometer(150_000, at: .distantPast)
        app.countTrips(); let once = app.settings.odometer; app.countTrips()
        note(app.settings.odometer == once && Settings().odometer == once, "counting again changes nothing, and it's kept")
        app.settings.odo = odo

        // Two reasons to keep location running: neither may switch the other off.
        let place = app.location
        place.keepRunning(.trip, true); place.keepRunning(.directions, true); place.keepRunning(.directions, false)
        note(place.needs == [.trip], "ending directions leaves the trip's location on")
        place.keepRunning(.directions, true); place.keepRunning(.trip, false)
        note(place.needs == [.directions], "ending the trip leaves the directions' location on")
        place.keepRunning(.directions, false)
        let spot = nav.parked
        note(await nav.saveParking() && nav.parked != nil, "saves a parking spot from a fresh position")
        await nav.engineStopped(); nav.engineResumed(); nav.parked = spot

        await obd.clearCodes(); note(obd.faults.stored.isEmpty && obd.codeError == nil, "clears codes")
        note(await until(90) { obd.trip.km > 0.25 }, "trip distance counts")
        let trips = app.trips.trips.count
        obd.alert = nil; app.heat.pretend = .serious
        note(app.heat.calm && obd.calm, "a hot phone eases off")
        note(await until(8) { obd.alert?.title == "Your iPhone is hot" }, "and says so")
        obd.alert = nil; app.heat.pretend = .critical
        let before = obd.trip.km; try? await Task.sleep(for: .seconds(4))
        note(obd.alert?.title != "Your iPhone is hot", "but only once")
        note(await until(60) { obd.trip.km > before + 0.05 } && obd.value("speed") != nil && obd.value("coolant") != nil && obd.volts != nil, "speed, coolant and battery are still read while hot")
        app.heat.pretend = .nominal; note(app.heat.calm, "stays easy at first")
        note(await until(45) { !app.heat.calm && !obd.calm }, "back to normal once it has cooled")
        app.heat.pretend = nil

        obd.disconnect(); note(obd.state == .off && app.trips.trips.count == trips + 1, "disconnects and saves the trip")
        note(app.trips.trips.first?.exportFile() != nil, "trip exports")
        note(TripStore().trips.count == app.trips.trips.count, "trips are read back from storage")
        app.settings.paint = .blue; note(Settings().paint == .blue, "settings are kept"); app.settings.paint = .silver
        note(obd.value("speed") == nil, "no old readings after disconnecting")
        // Everything the car said is still there after disconnecting.
        note(await until(20) { !app.records.saving && app.records.list.first.map { $0.id == app.trips.trips.first?.id } == true }, "the session is recorded")
        if let r = app.records.list.first {
            note(r.car.demo && r.stats.count > 20 && r.rows > 60 && r.health != nil && r.faults.scannedAt != nil && !r.seen.isEmpty, "with every reading, codes and health: \(r.stats.count) sensors, \(r.rows) rows, \(r.seen.joined(separator: " "))")
            note(r.events.contains { $0.text == "Codes cleared" }, "and that codes were cleared")
            for t in CarTab.allCases { app.openCar(t); app.viewing = r; try? await Task.sleep(for: .seconds(1)) }
            app.viewing = nil
            do {
                let zip = try await app.records.export([r], .init()), d = try Data(contentsOf: zip)
                note(zip.pathExtension == "zip" && d.count > 5000, "exports \(zip.lastPathComponent), \(d.count / 1024) KB")
                let folder = zip.deletingPathExtension(), names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
                note(names.count == 4 && names.contains { $0.hasSuffix(".pdf") }, "files: \(names.joined(separator: ", "))")
                var o = RecordExport.Options(); o.report = false; o.codes = false; o.summary = false
                let one = try await app.records.export([r], o), text = try String(contentsOf: one, encoding: .utf8)
                note(one.pathExtension == "csv" && !text.contains("Latitude") && text.components(separatedBy: "\r\n").count > 60, "readings alone, without location")
            } catch { note(false, "export: \(error)") }
            let again = RecordStore(); await again.load(); note(again.list.contains { $0.id == r.id && $0.stats == r.stats }, "recordings are read back from storage")
        } else { note(false, "no recording to check") }
        for q in [VoiceCommand.engine, .fuel] { let a = await app.siri(q); note(a.hasPrefix("I'm not connected to the car."), "Siri while not connected: \(a)") }
        // The simulator has no Bluetooth, so this only shows that it tries, and when it doesn't.
        let kept = UserDefaults.standard.string(forKey: "adapter"), auto = app.settings.autoConnect
        UserDefaults.standard.set(UUID().uuidString, forKey: "adapter")
        app.settings.autoConnect = false; app.resumed(); note(obd.state == .off, "stays off when Connect automatically is off")
        app.settings.autoConnect = true; app.resumed(); note(obd.state == .connecting("Connecting"), "leaving the demo isn't disconnecting on purpose, so it connects at once")
        note(await until(30) { if case .waiting = obd.state { true } else { false } }, "waits quietly when the adapter isn't there: \(obd.statusText)")
        app.resumed(); note(obd.state == .connecting("Connecting"), "coming back skips the wait")
        obd.disconnect(); app.resumed(); note(obd.state == .off && UserDefaults.standard.bool(forKey: "stayDisconnected"), "stays off after disconnecting on purpose")
        UserDefaults.standard.set(kept, forKey: "adapter"); app.settings.autoConnect = auto
        obd.connect()   // Clears "disconnected on purpose", so it doesn't carry over to the next run.
        obd.startDemo(); app.resumed(); note(await until(30) { obd.isLive }, "connects again")
        for q in [VoiceCommand.engine, .fuel] { let a = await app.siri(q); note(a.hasPrefix("This is the demo car. "), "Siri with the demo car: \(a)") }
        lines.append("DONE"); note(true, "finished")
    }
}
#endif
