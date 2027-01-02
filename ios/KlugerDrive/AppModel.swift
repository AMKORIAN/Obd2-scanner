import AVFoundation
import CoreLocation
import SwiftUI

enum Screen: String, CaseIterable, Identifiable {
    case dashboard, grid, maps, phone, messages, music, calendar, kluger, fuel, trips, weather, headup, settings
    var id: String { rawValue }
    static let apps: [Screen] = [.maps, .phone, .messages, .music, .calendar, .kluger, .fuel, .trips, .weather, .headup, .settings]
    var name: String {
        switch self { case .dashboard: "Dashboard"; case .grid: "Apps"; case .maps: "Maps"; case .phone: "Phone"; case .messages: "Messages"; case .music: "Music"; case .calendar: "Calendar"
        case .kluger: "Kluger"; case .fuel: "Fuel"; case .trips: "Trips"; case .weather: "Weather"; case .headup: "Head-up"; case .settings: "Settings" }
    }
    var symbol: String {
        switch self { case .dashboard: "house"; case .grid: "square.grid.2x2"; case .maps: "location"; case .phone: "phone"; case .messages: "message"
        case .music: "music.note"; case .calendar: "calendar"; case .kluger: "gauge.with.needle"; case .fuel: "fuelpump"; case .trips: "point.topleft.down.to.point.bottomright.curvepath"; case .weather: "cloud.sun"
        case .headup: "windshield.front.and.heat.waves"; case .settings: "gearshape" }
    }
}

enum CarTab: String, CaseIterable { case gauges = "Gauges", health = "Health", codes = "Codes", sensors = "Sensors", records = "Records", service = "Service" }

@MainActor @Observable final class AppModel {
    static let shared = AppModel()

    let settings = Settings()
    let trips = TripStore()
    let records = RecordStore()
    let location = LocationService()
    let nav: Navigator
    let obd: OBDManager
    let music: MusicService
    let contacts = ContactsService()
    let calendar = CalendarService()
    let weather = WeatherService()
    let voice = VoiceAssistant()
    let speaker = Speaker()
    let fuel = FuelService()
    let heat = HeatMonitor()
    let road: RoadGuide

    var screen = Screen.dashboard
    var carTab = CarTab.gauges
    /// An earlier session picked from Records. The Kluger screen shows it instead of the car until it's closed.
    var viewing: Recording?
    var recents: [Screen] = Store.load("recentApps", [Screen.maps.rawValue, Screen.kluger.rawValue, Screen.music.rawValue]).compactMap(Screen.init) {
        didSet { Store.save("recentApps", recents.map(\.rawValue)) }
    }
    var draft: Draft?
    var fuelTab = FuelTab.prices
    var fillUp: FillUp?
    var booting = true
    var homeTime: TimeInterval?
    /// Ticks each minute so the look can follow the sun.
    private var clock = Date()
    @ObservationIgnored private var launched = false
    @ObservationIgnored private var lastHomeCheck = Date.distantPast

    struct Draft: Identifiable { let id = UUID(); let number: String, name: String, body: String }

    init() {
        nav = Navigator(location: location, settings: settings)
        obd = OBDManager(settings: settings, trips: trips, records: records)
        music = MusicService(settings: settings)
        road = RoadGuide(settings: settings)
        road.speak = { [weak self] in self?.speaker.say($0) }
        road.along = { [nav] in nav.metresAhead(to: $0) }
        obd.postedLimit = { [road] in road.allowed }
        records.location = { [location] in location.location }
        trips.location = { [location] in location.location }
        nav.carSpeed = { [obd] in obd.speedNow.map { $0 / 3.6 } }
        nav.speak = { [weak self] in guard let self, self.settings.voiceGuidance else { return }; self.speaker.say($0) }
        obd.onSpeak = { [weak self] in self?.speaker.say($0) }
        trips.onSaved = { [weak self] in self?.countTrips(); self?.remindService() }
        obd.onOdometer = { [weak self] in self?.carOdometer($0) }
        // Includes a drive recovered from a crash, or one saved just before it was counted.
        countTrips()
        obd.onEngine = { [weak self] in self?.engine($0) }
        voice.onSpeak = { [weak self] in self?.speaker.say($0, always: true) }
        voice.onMicrophone = { [weak self] on in if on { self?.speaker.stop() }; self?.speaker.hold = on }
        voice.onCommand = { [weak self] in await self?.handle($0) ?? "" }
        heat.onChange = { [weak self] in self?.eased($0) }
        location.onUpdate = { [weak self] l in self?.moved(l) }
    }

    /// Follows the real car's engine: location keeps running through the trip.
    private func engine(_ e: OBDManager.Engine) {
        switch e {
        case .started: location.keepRunning(.trip, true)
        case .tripEnded: location.keepRunning(.trip, false)
        }
    }

    // MARK: Parking

    @ObservationIgnored private var leaving: Task<Void, Never>?
    @ObservationIgnored private var away: Task<Void, Never>?
    @ObservationIgnored private var parkedByItself: Date?

    /// The car is parked when the phone loses the car's Bluetooth audio.
    private func watchCarAudio() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let gone = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            let before = (n.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription)?.outputs.map(\.portName) ?? []
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portName)
                if ParkingRule.leftCar(before: before, now: now, deviceGone: gone) { self.leftCar() } else { self.inCar(); self.elsewhere() }
            }
        }
        inCar()
    }
    /// Location keeps running while the phone is on the car's audio, so the spot is also saved with another app open or the screen off.
    private func inCar() {
        guard MusicService.inCar, UIApplication.shared.applicationState == .active || !location.needs.isEmpty else { return }
        location.keepRunning(.carAudio, true)
    }
    /// The sound went to headphones or another speaker. 207FM can then leave unnoticed, so don't keep GPS on waiting for it.
    private func elsewhere() {
        away?.cancel(); away = nil
        guard !MusicService.inCar, location.needs.contains(.carAudio) else { return }
        away = Task {
            // The microphone borrows the sound for a moment too.
            try? await Task.sleep(for: .seconds(300))
            guard !Task.isCancelled, !MusicService.inCar else { return }
            location.keepRunning(.carAudio, false)
        }
    }
    private func leftCar() {
        // Without this the app may have been asleep, and the news is old: the phone could be anywhere by now.
        guard location.needs.contains(.carAudio) else { return }
        leaving?.cancel()
        leaving = Task {
            // Where it is right now, before the phone is carried away.
            let spot = await location.fresh(within: 10)
            let standing = spot.map { ParkingRule.standing(speed: $0.speed) } ?? true
            // A short dropout isn't parking. On the road it gets longer to come back.
            for _ in 0..<(standing ? 5 : 60) {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled || MusicService.inCar { return }
            }
            if let spot, standing { nav.park(at: spot); parkedByItself = Date() }
            location.keepRunning(.carAudio, false)
        }
    }
    /// From the Shortcuts automation, which also works when the app is closed. `place` is the position Shortcuts found, for when iOS won't give the app one.
    func parkedFromShortcut(_ place: CLLocation?) async -> Bool {
        // The app has most likely seen it too, and sooner.
        if leaving != nil { await leaving?.value }
        if let p = parkedByItself, -p.timeIntervalSinceNow < 120 { return true }
        let here = await location.fresh(within: 10, wait: 5)
        if let here, !ParkingRule.standing(speed: here.speed) { return false }
        guard let l = here ?? place else { return false }
        nav.park(at: l); parkedByItself = Date()
        return true
    }

    /// Asked for by hand, so say how it went.
    func saveParking() async {
        let ok = await nav.saveParking()
        if ok, settings.voiceGuidance { speaker.say("Parking spot saved.") }
        obd.alert = ok ? CarAlert(title: "Parking spot saved", detail: "", symbol: "parkingsign.circle", critical: false)
            : CarAlert(title: "Parking spot not saved", detail: "Your iPhone couldn't get an accurate position just now. \(nav.parked == nil ? "Try again outside." : "The last spot is still saved.")", symbol: "location.slash", critical: false)
    }

    /// One short notice when the phone gets hot. Going back to normal needs none.
    private func eased(_ calm: Bool) {
        obd.calm = calm
        guard calm else { return }
        Task {
            // A warning about the car matters more, so let it be seen first.
            for _ in 0..<12 where obd.alert?.critical == true { try? await Task.sleep(for: .seconds(5)) }
            guard heat.calm, obd.alert?.critical != true else { return }
            obd.alert = CarAlert(title: "Your iPhone is hot", detail: "The map is simpler until it cools. Directions, speed and warnings still work.", symbol: "thermometer.sun", critical: false)
        }
    }

    // MARK: Odometer

    /// Offers every real trip to the odometer, which ignores the ones it has already counted.
    func countTrips() {
        guard var o = settings.odo else { return }
        for t in trips.trips.reversed() where !t.demo { o.add(trip: t.id, km: t.summary.km, ended: t.summary.end) }
        settings.odo = o // Also stores the starting point the first time, after an update from an older version.
    }
    func setOdometer(_ km: Double) { settings.odo = Odometer(km, during: trips.current, tripKm: obd.isDemo ? 0 : obd.trip.km) }
    private func carOdometer(_ km: Double) {
        // The car's own figure wins. Saving it for every tenth would be wasteful.
        if let o = settings.odo, o.fromCar, abs(o.reading - km) < 1 { return }
        settings.odo = Odometer(km, fromCar: true, during: trips.current, tripKm: obd.trip.km)
    }

    @ObservationIgnored private var reminding = false
    /// Mentions services that are close, once a day each, when the driver can see it and nothing else is showing.
    func remindService() {
        guard !reminding else { return }
        reminding = true
        Task {
            defer { reminding = false }
            for _ in 0..<12 {
                try? await Task.sleep(for: .seconds(5))
                guard UIApplication.shared.applicationState == .active else { return }
                if booting || obd.alert != nil { continue }
                let list = ServiceReminder.due(odometer: settings.odometer, serviced: settings.serviced, told: settings.serviceTold)
                guard let t = ServiceReminder.text(list) else { return }
                for d in list { settings.serviceTold[d.id] = Date() }
                obd.alert = CarAlert(title: t.title, detail: t.detail, symbol: "wrench.and.screwdriver", critical: false)
                return
            }
        }
    }

    /// Trips from before full recording are brought in once, with the few readings they kept.
    private func loadRecords() async {
        let done = "recordsHaveOldTrips", first = !UserDefaults.standard.bool(forKey: done)
        await records.load(older: first ? trips.trips : [])
        if first { UserDefaults.standard.set(true, forKey: done) }
    }
    func delete(_ t: Trip) { trips.delete(t); records.delete([t.id]); if viewing?.id == t.id { viewing = nil } }

    /// Going to the background: the app may not come back, so nothing should be left unsaved.
    func suspended() { left = Date(); obd.checkpoint(); music.suspended() }

    @ObservationIgnored private var left: Date?
    /// Called by the Shortcuts automation when the phone joins 207FM. The music waits until the app is on the screen,
    /// because Spotify may have to open for a second first.
    func startDrive() async {
        for _ in 0..<300 where UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .milliseconds(200)) }
        guard UIApplication.shared.applicationState == .active else { return }
        obd.resume()
        music.startInCar()
    }
    /// Also works when the automation only opens the app, or it's opened by hand in the car.
    private func checkCarAudio() {
        guard ConnectRule.isNewDrive(away: left.map { Date().timeIntervalSince($0) }) else { return }
        Task {
            // The sound can take a few seconds to move over to the car.
            for _ in 0..<8 {
                if MusicService.inCar { inCar(); await startDrive(); return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func start() {
        UIApplication.shared.isIdleTimerDisabled = true
        location.start(); contacts.start(); calendar.start(); heat.start(); road.start(); obd.resume(); watchCarAudio()
        Task { await loadRecords() }
        Task {
            // Spotify may need the screen for a second, and only an app that's fully open can hand over to it.
            // Siri can also wake the app without showing it, and that shouldn't start the music.
            while UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .milliseconds(150)) }
            music.start()
        }
        Task { [weak self] in
            while let self { self.clock = Date(); try? await Task.sleep(for: .seconds(60)) }
        }
    }
    /// Back from another app: pick up anything that changed meanwhile.
    func resumed() { obd.resume(); clock = Date(); calendar.load(); remindService(); if launched { music.resumed() }; launched = true; inCar(); checkCarAudio() }

    func open(_ s: Screen) {
        withAnimation(.spring(duration: 0.38, bounce: 0.12)) { screen = s }
        guard s != .dashboard, s != .grid, s != .headup else { return }
        if !recents.contains(s) { recents = Array(([s] + recents.filter { $0 != .music }).prefix(2)) + [.music] }   // Music keeps its place.
    }
    func openCar(_ t: CarTab) { carTab = t; viewing = nil; open(.kluger) }

    private func moved(_ l: CLLocation) {
        nav.update(l)
        road.update(l)
        if !location.simulated { obd.moved(l) }
        // The demo car and the previewed drive should agree on speed.
        obd.simulator?.speedOverride = nav.isDriving && nav.previewDrive ? nav.previewSpeed : nil
        Task { await weather.refresh(l) }
        if !nav.isDriving, let h = settings.home, Date().timeIntervalSince(lastHomeCheck) > 300 {
            lastHomeCheck = Date()
            Task { homeTime = (nav.distance(to: h) ?? 0) > 400 ? await nav.travelTime(to: h) : nil }
        }
    }

    /// km/h from the car when connected, otherwise from GPS.
    var speed: Double? { (obd.isLive ? obd.value("speed") : nil) ?? location.gpsSpeed }
    var isMoving: Bool { (speed ?? 0) > 8 && !obd.isDemo && !location.simulated }
    var typingLocked: Bool { settings.lockTyping && isMoving }

    var isNight: Bool {
        switch settings.appearance {
        case .day: return false
        case .night: return true
        case .auto:
            if let near = weather.forecast?.hours.min(by: { abs($0.date.timeIntervalSince(clock)) < abs($1.date.timeIntervalSince(clock)) }), abs(near.date.timeIntervalSince(clock)) < 3600 { return !near.day }
            let h = Calendar.current.component(.hour, from: clock)
            return !(h >= 6 && h < 18)
        }
    }

    // MARK: Going places

    /// The dashboard has the whole map too, so only other screens need to change.
    private func showMap() { if screen != .dashboard { open(.maps) } }
    func go(to p: Place) async { showMap(); await nav.choose(p) }
    func nearby(_ q: String, _ title: String) async {
        showMap(); await nav.search(q, title: title)
        if nav.isDriving || screen == .dashboard, let e = nav.error { obd.alert = CarAlert(title: e, detail: "", symbol: "magnifyingglass", critical: false) }
    }

    /// Prices when they're set up, otherwise the nearest servos.
    func petrol() {
        if fuel.hasKey { fuelTab = .prices; open(.fuel) } else { Task { await nearby("petrol station", "Petrol") } }
    }

    func etaMessage() -> String {
        guard nav.isDriving, let d = nav.destination else { return "I'm driving at the moment. I'll reply when I stop." }
        return "On my way to \(d.name). I should be there around \(nav.arrival.formatted(date: .omitted, time: .shortened))."
    }

    // MARK: Voice

    func handle(_ text: String) async -> String { await perform(VoiceCommand.parse(text)) }

    func perform(_ command: VoiceCommand) async -> String {
        func start(_ p: Place?) async -> String {
            guard let p else { return "I couldn't find that place." }
            await go(to: p)
            guard nav.route != nil else { return nav.error ?? "I couldn't find a route." }
            nav.start()
            return ""
        }
        switch command {
        case .navigate(let q):
            if let p = settings.saved.first(where: { $0.name.lowercased() == q.lowercased() }) { return await start(p) }
            return await start(await nav.bestMatch(q))
        case .goHome: return settings.home == nil ? "You haven't set your home yet. Search for it in Maps and tap Set as home." : await start(settings.home)
        case .goWork: return settings.work == nil ? "You haven't set your work yet. Search for it in Maps and tap Set as work." : await start(settings.work)
        case .stopNavigation: nav.cancel(); return "Navigation stopped."
        case .nearby(let q):
            await nearby(q, q.capitalized)
            return nav.results.first.map { "The closest is \($0.name ?? q)\(nav.distance(to: Navigator.place($0)).map { ", \(Maneuver.spokenDistance($0)) away" } ?? "")." } ?? nav.error ?? ""
        case .call(let who):
            if who.filter(\.isNumber).count >= 3 { Phone.call(who); return "" }
            guard let p = contacts.find(who), let n = p.numbers.first else { return "I couldn't find \(who) in your contacts." }
            Phone.call(n); return "Calling \(p.name)."
        case .message(let who, let body):
            guard let p = contacts.find(who), let n = p.numbers.first else { return "I couldn't find \(who) in your contacts." }
            draft = Draft(number: n, name: p.name, body: body.prefix(1).uppercased() + body.dropFirst())
            return "Ready for \(p.name). Tap send when you're happy with it."
        case .play(nil): music.play(); return ""
        case .play(let q?):
            guard music.ready else { open(.music); return "Set up music first, then I can play \(q)." }
            return await music.play(matching: q).map { "Playing \($0)." } ?? "I couldn't find \(q)."
        case .pause: music.pause(); return ""
        case .next: music.next(); return ""
        case .previous: music.previous(); return ""
        case .fuel:
            return await fuelReply()
        case .engine:
            if obd.isLive { openCar(.health) }
            return await healthReply()
        case .codes:
            guard obd.isLive else { return notConnected }
            openCar(.codes)
            guard obd.faults.scannedAt != nil else { return obd.codeError ?? "Still reading the codes. Ask me again in a moment." }
            let all = obd.faults.stored + obd.faults.pending
            return all.isEmpty ? "No trouble codes." : "\(all.count) code\(all.count == 1 ? "" : "s"). " + all.prefix(2).map { DTCDatabase.describe($0).title }.joined(separator: ". ")
        case .weather:
            guard let f = weather.forecast else { return "I don't have the forecast yet." }
            open(.weather)
            return "\(Int(f.temp.rounded())) degrees and \(Forecast.text(f.code).lowercased()) in \(f.place).\(f.headsUp.map { " \($0)." } ?? "")"
        case .parked:
            guard let p = nav.parked else { return "I haven't saved a parking spot yet." }
            nav.openInAppleMaps(p, walking: true); return "Here's the way back to your Kluger."
        case .eta: return nav.isDriving ? "\(Navigator.minutes(nav.remainingTime)) to go. You'll arrive around \(nav.arrival.formatted(date: .omitted, time: .shortened))." : "You're not navigating anywhere."
        case .speed: return speed.map { "\(Int($0)) kilometres an hour." } ?? "I can't tell yet."
        case .calendar:
            guard let e = calendar.next else { return "Nothing coming up." }
            return "\(e.title), \(e.start.formatted(.relative(presentation: .named)))."
        case .hud: open(.headup); return ""
        case .unknown(let s): return "I heard “\(s)”. Try “take me home”, “find petrol” or “how's my car”."
        }
    }

    private var notConnected: String {
        switch obd.state {
        case .connecting, .scanning: "I'm still connecting to the car. Ask me again in a moment."
        case .live: "The car has stopped answering, so I have no current readings."
        default: "I'm not connected to the car."
        }
    }
    private var demoNote: String { obd.isDemo ? "This is the demo car. " : "" }

    private func healthReply() async -> String {
        guard await obd.fresh() else { return notConnected }
        let warm = obd.value("coolant").map { " Coolant is \(Int($0)) degrees." } ?? ""
        guard let h = obd.health else { return demoNote + "Still checking." + warm }
        let worst = h.findings.first { $0.level == .critical || $0.level == .warning }
        return demoNote + "Health score \(h.score) out of 100.\(warm) " + (worst.map { "Main thing to look at: \($0.title)." } ?? "Nothing needs attention.")
    }

    private func fuelReply() async -> String {
        guard await obd.fresh(pid: 0x2F, key: "fuelLevel") else {
            if obd.isLive, await obd.fresh(wait: 1) { return demoNote + "I'm still reading the fuel level. Ask me again in a moment." }
            // The tank is worked out from the last fill-up and the driving since, so it's still a fair guess.
            guard let l = settings.tankLitres else { return notConnected }
            return notConnected + " Going by your last fill-up, there's an estimated \(Int(l / Kluger.tankLitres * 100)) percent, or roughly \(Int(l / max(6, settings.economy) * 100)) kilometres."
        }
        guard let f = obd.fuelPercent else { return demoNote + "Your Kluger doesn't report its fuel level. Tap Filled up on the Gauges screen and I'll track it from there." }
        return demoNote + "About \(Int(f)) percent, good for roughly \(Int(obd.rangeKm ?? 0)) kilometres."
    }

    /// The same commands, asked through Siri. Questions are answered without changing what's on the screen.
    func siri(_ command: VoiceCommand) async -> String {
        switch command {
        case .fuel: return await fuelReply()
        case .engine: return await healthReply()
        default: break
        }
        speaker.letSiriFinish()
        // The app may only just have opened, and routes start from here.
        if command != .parked, await location.fresh(within: 30, wait: 8) == nil, location.location == nil {
            return "I can't tell where you are yet. Check that Kluger Drive is allowed to use your location."
        }
        let said = await perform(command)
        return said.isEmpty ? "On our way." : said
    }
}
