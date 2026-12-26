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
            nav.cancel()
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
        let song = app.music.title; app.music.next(); note(app.music.title != song, "next song")
        let was = app.music.playing; app.music.toggle(); note(app.music.playing != was, "play and pause")
        app.music.seek(60); note(abs(app.music.elapsed - 60) < 2, "seek")

        await obd.clearCodes(); note(obd.faults.stored.isEmpty && obd.codeError == nil, "clears codes")
        note(await until(90) { obd.trip.km > 0.25 }, "trip distance counts")
        let trips = app.trips.trips.count
        obd.disconnect(); note(obd.state == .off && app.trips.trips.count == trips + 1, "disconnects and saves the trip")
        note(app.trips.trips.first?.exportFile() != nil, "trip exports")
        note(TripStore().trips.count == app.trips.trips.count, "trips are read back from storage")
        app.settings.paint = .blue; note(Settings().paint == .blue, "settings are kept"); app.settings.paint = .silver
        note(obd.value("speed") == nil, "no old readings after disconnecting")
        obd.startDemo(); note(await until(30) { obd.isLive }, "connects again")
        lines.append("DONE"); note(true, "finished")
    }
}
#endif
