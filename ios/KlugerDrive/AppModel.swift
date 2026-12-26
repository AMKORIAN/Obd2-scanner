import CoreLocation
import SwiftUI

enum Screen: String, CaseIterable, Identifiable {
    case dashboard, grid, maps, phone, messages, music, calendar, kluger, trips, weather, headup, settings
    var id: String { rawValue }
    static let apps: [Screen] = [.maps, .phone, .messages, .music, .calendar, .kluger, .trips, .weather, .headup, .settings]
    var name: String {
        switch self { case .dashboard: "Dashboard"; case .grid: "Apps"; case .maps: "Maps"; case .phone: "Phone"; case .messages: "Messages"; case .music: "Music"; case .calendar: "Calendar"
        case .kluger: "Kluger"; case .trips: "Trips"; case .weather: "Weather"; case .headup: "Head-up"; case .settings: "Settings" }
    }
    var symbol: String {
        switch self { case .dashboard: "rectangle.split.2x1.fill"; case .grid: "square.grid.2x2.fill"; case .maps: "location.north.fill"; case .phone: "phone.fill"; case .messages: "message.fill"
        case .music: "music.note"; case .calendar: "calendar"; case .kluger: "gauge.with.needle.fill"; case .trips: "point.topleft.down.to.point.bottomright.curvepath.fill"; case .weather: "cloud.sun.fill"
        case .headup: "windshield.front.and.heat.waves"; case .settings: "gearshape.fill" }
    }
    var colours: [UInt32] {
        switch self { case .maps: [0x35B48F, 0x1B7F6D]; case .phone: [0x58C46B, 0x2C9447]; case .messages: [0x4FA3EE, 0x2470C8]; case .music: [0xEE6276, 0xBE2E50]; case .calendar: [0xFBF7EF, 0xE4DDCF]
        case .kluger: [0xFFAF45, 0xDB6E15]; case .trips: [0x9A7BE0, 0x6748B4]; case .weather: [0x6FA9E8, 0x33609F]; case .headup: [0x2A3239, 0x0E1317]; default: [0x8D979F, 0x59636C] }
    }
}

enum CarTab: String, CaseIterable { case gauges = "Gauges", health = "Health", codes = "Codes", sensors = "Sensors", service = "Service" }

@MainActor @Observable final class AppModel {
    let settings = Settings()
    let trips = TripStore()
    let location = LocationService()
    let nav: Navigator
    let obd: OBDManager
    let music = MusicService()
    let contacts = ContactsService()
    let calendar = CalendarService()
    let weather = WeatherService()
    let voice = VoiceAssistant()
    let speaker = Speaker()

    var screen = Screen.dashboard
    var carTab = CarTab.gauges
    var recents: [Screen] = Store.load("recentApps", [Screen.maps.rawValue, Screen.kluger.rawValue, Screen.music.rawValue]).compactMap(Screen.init) {
        didSet { Store.save("recentApps", recents.map(\.rawValue)) }
    }
    var draft: Draft?
    var booting = true
    var homeTime: TimeInterval?
    @ObservationIgnored private var lastHomeCheck = Date.distantPast
    @ObservationIgnored private var previewSync: Task<Void, Never>?

    struct Draft: Identifiable { let id = UUID(); let number: String, name: String, body: String }

    init() {
        nav = Navigator(location: location, settings: settings)
        obd = OBDManager(settings: settings, trips: trips)
        trips.location = { [location] in location.location }
        nav.speak = { [weak self] in guard let self, self.settings.voiceGuidance else { return }; self.speaker.say($0) }
        obd.onSpeak = { [weak self] in self?.speaker.say($0) }
        obd.onEngineOff = { [weak self] in guard let self, !self.obd.isDemo else { return }; self.nav.saveParking() }
        voice.onSpeak = { [weak self] in self?.speaker.say($0, always: true) }
        voice.onCommand = { [weak self] in await self?.handle($0) ?? "" }
        location.onUpdate = { [weak self] l in self?.moved(l) }
    }

    func start() {
        UIApplication.shared.isIdleTimerDisabled = true
        location.start(); music.start(); contacts.start(); calendar.start(); obd.resume()
    }

    func open(_ s: Screen) {
        withAnimation(.spring(duration: 0.38, bounce: 0.12)) { screen = s }
        guard s != .dashboard, s != .grid, s != .headup else { return }
        if !recents.contains(s) { recents = Array(([s] + recents).prefix(3)) }
    }
    func openCar(_ t: CarTab) { carTab = t; open(.kluger) }

    private func moved(_ l: CLLocation) {
        nav.update(l)
        // The demo car and the previewed drive should agree on speed.
        obd.simulator?.speedOverride = nav.isDriving && nav.previewDrive ? nav.previewSpeed : nil
        Task { await weather.refresh(l) }
        if !nav.isDriving, let h = settings.home, Date().timeIntervalSince(lastHomeCheck) > 300 {
            lastHomeCheck = Date()
            Task { homeTime = (nav.distance(to: h) ?? 0) > 400 ? await nav.travelTime(to: h) : nil }
        }
    }

    /// km/h from the car when connected, otherwise from GPS.
    var speed: Double? { obd.value("speed") ?? location.gpsSpeed }
    var isMoving: Bool { (speed ?? 0) > 8 && !obd.isDemo && !location.simulated }
    var typingLocked: Bool { settings.lockTyping && isMoving }

    var isNight: Bool {
        switch settings.appearance {
        case .day: return false
        case .night: return true
        case .auto:
            let h = Calendar.current.component(.hour, from: Date())
            return !(h >= 6 && h < 18)
        }
    }

    // MARK: Going places

    func go(to p: Place) async { open(.maps); await nav.choose(p) }
    func nearby(_ q: String, _ title: String) async { open(.maps); await nav.search(q, title: title) }

    func etaMessage() -> String {
        guard nav.isDriving, let d = nav.destination else { return "I'm driving at the moment. I'll reply when I stop." }
        return "On my way to \(d.name). I should be there around \(nav.arrival.formatted(date: .omitted, time: .shortened))."
    }

    // MARK: Voice

    func handle(_ text: String) async -> String {
        func start(_ p: Place?) async -> String {
            guard let p else { return "I couldn't find that place." }
            await go(to: p)
            guard nav.route != nil else { return nav.error ?? "I couldn't find a route." }
            nav.start()
            return ""
        }
        switch VoiceCommand.parse(text) {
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
        case .play(let q?): return music.play(matching: q).map { "Playing \($0)." } ?? "I couldn't find \(q) in your library."
        case .pause: music.pause(); return ""
        case .next: music.next(); return ""
        case .previous: music.previous(); return ""
        case .fuel:
            guard let f = obd.fuelPercent else { return obd.isLive ? "Your Kluger doesn't report its fuel level. Tap Filled up on the Gauges screen and I'll track it from there." : "Connect the car first." }
            return "About \(Int(f)) percent, good for roughly \(Int(obd.rangeKm ?? 0)) kilometres."
        case .engine:
            guard obd.isLive else { return "I'm not connected to the car." }
            openCar(.health)
            let warm = obd.value("coolant").map { " Coolant is \(Int($0)) degrees." } ?? ""
            guard let h = obd.health else { return "Still checking." + warm }
            let worst = h.findings.first { $0.level == .critical || $0.level == .warning }
            return "Health score \(h.score) out of 100.\(warm) " + (worst.map { "Main thing to look at: \($0.title)." } ?? "Nothing needs attention.")
        case .codes:
            guard obd.isLive else { return "I'm not connected to the car." }
            openCar(.codes)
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
}
