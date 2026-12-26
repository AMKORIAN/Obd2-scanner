import MapKit
import SwiftUI

/// Search, routes and turn-by-turn guidance on Apple Maps.
@MainActor @Observable final class Navigator: NSObject, MKLocalSearchCompleterDelegate {
    enum Phase { case idle, results, choosing, driving, arrived }
    struct Turn: Equatable { let text: String, symbol: String, end: Double }

    private(set) var phase = Phase.idle
    var query = "" { didSet { if query != oldValue { updateCompletions() } } }
    private(set) var completions: [MKLocalSearchCompletion] = []
    private(set) var results: [MKMapItem] = []
    private(set) var resultsTitle = ""
    private(set) var destination: Place?
    /// Apple's own record of the destination, with its phone number and opening hours, when it came from a search.
    private(set) var item: MKMapItem?
    private(set) var routes: [MKRoute] = []
    /// Where each route is furthest from the others, which is the clearest spot for its label.
    private(set) var labels: [CLLocationCoordinate2D] = []
    private(set) var selected = 0
    private(set) var busy = false
    var error: String?

    private(set) var turn: Turn?
    private(set) var after: Turn?
    private(set) var toTurn = 0.0
    /// The stretch just driven, drawn in grey, and the arrow painted over the next turn.
    private(set) var passed: [CLLocationCoordinate2D] = []
    private(set) var arrow: [CLLocationCoordinate2D] = []
    private(set) var arrowHead: [CLLocationCoordinate2D] = []
    private(set) var remaining = 0.0
    private(set) var remainingTime = 0.0
    private(set) var snapped: CLLocationCoordinate2D?
    private(set) var snappedBearing: Double?
    private(set) var rerouting = false
    private(set) var previewDrive = false
    /// Speed of the previewed drive in km/h, so the demo car can match it.
    private(set) var previewSpeed: Double?
    var parked: Place? = Store.load("parked", nil) { didSet { Store.save("parked", parked) } }

    @ObservationIgnored var speak: ((String) -> Void)?
    @ObservationIgnored private let location: LocationService
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let completer = MKLocalSearchCompleter()
    @ObservationIgnored private var tracker = RouteTracker(points: [])
    @ObservationIgnored private var turns: [Turn] = []
    @ObservationIgnored private var spokenStages: Set<String> = []
    @ObservationIgnored private var offCount = 0
    @ObservationIgnored private var lastRefresh = Date()
    @ObservationIgnored private var pace = 0.0
    @ObservationIgnored private var sim: Task<Void, Never>?
    @ObservationIgnored private var lastReroute = Date.distantPast
    @ObservationIgnored private var searchID = 0
    /// The trip under way when another place was looked up, so closing the search carries on with it.
    private(set) var paused: (place: Place, route: MKRoute)?
    /// Where to carry on to after a stop on the way.
    private(set) var onward: Place?

    init(location: LocationService, settings: Settings) {
        self.location = location; self.settings = settings
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest, .query]
    }

    var isDriving: Bool { phase == .driving }
    var route: MKRoute? { routes.indices.contains(selected) ? routes[selected] : nil }
    var arrival: Date { Date().addingTimeInterval(remainingTime) }
    var region: MKCoordinateRegion? {
        location.location.map { MKCoordinateRegion(center: $0.coordinate, latitudinalMeters: 20_000, longitudinalMeters: 20_000) }
    }

    // MARK: Search

    private func updateCompletions() {
        if query.trimmingCharacters(in: .whitespaces).isEmpty { completions = []; completer.cancel(); return }
        if let r = region { completer.region = r }
        completer.queryFragment = query
    }
    func completerDidUpdateResults(_ c: MKLocalSearchCompleter) { completions = Array(c.results.prefix(8)) }
    func completer(_ c: MKLocalSearchCompleter, didFailWithError error: Error) { completions = [] }

    func search(_ text: String, title: String? = nil) async {
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = text
        if let g = region { r.region = g }
        await run(r, title ?? text.capitalized)
    }
    func search(_ c: MKLocalSearchCompletion) async { await run(MKLocalSearch.Request(completion: c), c.title) }

    private func run(_ r: MKLocalSearch.Request, _ title: String) async {
        busy = true; error = nil
        searchID += 1
        let id = searchID
        defer { if id == searchID { busy = false } }
        do {
            var items = try await Self.find(r)
            guard id == searchID else { return }
            if let me = location.location { items.sort { me.distance(from: $0.placemark.location ?? me) < me.distance(from: $1.placemark.location ?? me) } }
            query = ""
            if items.count == 1, let only = items.first { await choose(Self.place(only), item: only); return }
            if items.isEmpty { error = "Nothing found for \(title)."; return }
            pauseTrip()
            results = Array(items.prefix(12)); resultsTitle = title; destination = nil; routes = []
            phase = .results
        } catch { if id == searchID { self.error = "Couldn't search. Check your mobile signal." } }
    }

    /// One quiet retry: the first search after a weak signal often fails and the next one works.
    private static func find(_ r: MKLocalSearch.Request) async throws -> [MKMapItem] {
        if let first = try? await MKLocalSearch(request: r).start().mapItems, !first.isEmpty { return first }
        try await Task.sleep(for: .seconds(1))
        do { return try await MKLocalSearch(request: r).start().mapItems }
        catch let e as MKError where e.code == .placemarkNotFound { return [] }
    }

    /// Finds the single best match, for voice requests.
    func bestMatch(_ text: String) async -> Place? {
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = text
        if let g = region { r.region = g }
        return try? await Self.find(r).first.map(Self.place)
    }

    static func place(_ m: MKMapItem) -> Place {
        let p = m.placemark
        let sub = [p.thoroughfare.map { [p.subThoroughfare, $0].compactMap { $0 }.joined(separator: " ") }, p.locality].compactMap { $0 }.joined(separator: ", ")
        return Place(name: m.name ?? sub, subtitle: sub, latitude: p.coordinate.latitude, longitude: p.coordinate.longitude)
    }

    func distance(to p: Place) -> Double? { location.location?.distance(from: CLLocation(latitude: p.latitude, longitude: p.longitude)) }

    // MARK: Routes

    func choose(_ p: Place, item: MKMapItem? = nil) async {
        pauseTrip()
        searchID += 1
        let id = searchID
        destination = p; self.item = item; routes = []; labels = []; selected = 0; phase = .choosing; error = nil
        busy = true
        defer { if id == searchID { busy = false } }
        guard location.location != nil else { error = "Waiting for your location. Check that Location is allowed for Kluger Drive in iPhone Settings, then try again."; return }
        do {
            let found = try await directions(to: p)
            guard id == searchID, phase == .choosing else { return }
            labels = Self.labels(for: found)
            routes = found
            if found.isEmpty { error = "Apple Maps couldn't find a driving route there." }
        } catch { if id == searchID { self.error = "Apple Maps couldn't find a driving route there." } }
    }

    private static func labels(for routes: [MKRoute]) -> [CLLocationCoordinate2D] {
        let lines = routes.map { r in
            let n = r.polyline.pointCount, p = r.polyline.points()
            return stride(from: 0, to: n, by: max(1, n / 80)).map { p[$0].coordinate }
        }
        // Off the other routes, and well apart from the flag and the labels already placed.
        var placed = [lines.first?.last].compactMap { $0 }
        for (i, line) in lines.enumerated() {
            let middle = line.count > 8 ? Array(line[(line.count / 4)..<(line.count * 3 / 4)]) : line
            let others = lines.enumerated().filter { $0.offset != i }.flatMap(\.element)
            func room(_ c: CLLocationCoordinate2D) -> Double {
                let gap = others.map { RouteTracker.metres(c, $0) }.min() ?? .infinity
                return min(gap * 4, placed.map { RouteTracker.metres(c, $0) }.min() ?? .infinity)
            }
            guard let spot = middle.map({ ($0, room($0)) }).max(by: { $0.1 < $1.1 })?.0 else { return [] }
            placed.append(spot)
        }
        return Array(placed.dropFirst())
    }

    private func directions(to p: Place, alternatives: Bool = true) async throws -> [MKRoute] {
        guard let me = location.location else { throw OBDError("No location yet") }
        let r = MKDirections.Request()
        r.source = MKMapItem(placemark: MKPlacemark(coordinate: me.coordinate))
        r.destination = MKMapItem(placemark: MKPlacemark(coordinate: p.coordinate))
        r.transportType = .automobile
        r.requestsAlternateRoutes = alternatives
        r.tollPreference = settings.avoidTolls ? .avoid : .any
        r.highwayPreference = settings.avoidHighways ? .avoid : .any
        return try await MKDirections(request: r).calculate().routes
    }

    /// Driving time to a place without opening it, for the dashboard's suggestions.
    func travelTime(to p: Place) async -> TimeInterval? {
        guard let me = location.location else { return nil }
        let r = MKDirections.Request()
        r.source = MKMapItem(placemark: MKPlacemark(coordinate: me.coordinate))
        r.destination = MKMapItem(placemark: MKPlacemark(coordinate: p.coordinate))
        r.transportType = .automobile
        return try? await MKDirections(request: r).calculateETA().expectedTravelTime
    }

    func select(_ i: Int) { selected = i }

    private func stopPreview() {
        sim?.cancel(); sim = nil
        if previewDrive { previewDrive = false; previewSpeed = nil; location.simulate(nil) }
    }

    private func pauseTrip() {
        guard phase == .driving, let d = destination, let r = route else { return }
        paused = previewDrive ? nil : (d, r)
        stopPreview()
    }

    /// Closes a search or route choice. If a trip was under way, it carries on.
    func close() {
        guard let p = paused, phase == .results || phase == .choosing else { cancel(); return }
        searchID += 1; busy = false; error = nil; results = []; query = ""
        paused = nil; item = nil
        destination = p.place; routes = [p.route]; selected = 0
        begin(p.route)
        phase = .driving
        if let l = location.location { update(l) }
    }

    func cancel() {
        stopPreview()
        searchID += 1; busy = false; paused = nil; onward = nil; item = nil
        phase = .idle; routes = []; results = []; destination = nil; turn = nil; after = nil; snapped = nil; snappedBearing = nil
        passed = []; arrow = []; arrowHead = []; rerouting = false; query = ""; error = nil
        location.keepRunning(.directions, false)
    }

    // MARK: Guidance

    /// With `stop`, the trip already under way carries on after this place.
    func start(preview: Bool = false, stop: Bool = false) {
        guard let r = route, let d = destination else { return }
        settings.remember(d)
        onward = stop ? onward ?? paused?.place : nil
        paused = nil
        begin(r)
        previewDrive = preview
        phase = .driving
        location.keepRunning(.directions, !preview)
        speak?("Starting route to \(d.name). \(Self.minutes(remainingTime)).")
        if preview { runPreview() } else if let l = location.location { update(l) }
    }

    private func begin(_ r: MKRoute) {
        let n = r.polyline.pointCount
        var pts = [CLLocationCoordinate2D](repeating: .init(), count: n)
        r.polyline.getCoordinates(&pts, range: NSRange(location: 0, length: n))
        tracker = RouteTracker(points: pts)
        // In MapKit a step's instruction happens at the END of that step's line.
        var sum = 0.0
        turns = r.steps.compactMap { s in
            sum += s.distance
            return s.instructions.isEmpty ? nil : Turn(text: s.instructions, symbol: Maneuver.symbol(s.instructions), end: sum)
        }
        let scale = sum > 0 ? tracker.total / sum : 1
        turns = turns.map { Turn(text: $0.text, symbol: $0.symbol, end: $0.end * scale) }
        spokenStages = []; offCount = 0; lastRefresh = Date()
        pace = r.distance > 0 ? r.expectedTravelTime / r.distance : 0
        remaining = r.distance; remainingTime = r.expectedTravelTime
        turn = turns.first; after = turns.dropFirst().first; toTurn = turn?.end ?? 0
        passed = []; aim(turn)
    }

    private func aim(_ t: Turn?) {
        arrow = []; arrowHead = []
        // Nothing to point at on the last step: the flag marks the destination.
        guard let t, t.end < tracker.total - 46 else { return }
        arrow = tracker.slice(from: t.end - 48, to: t.end + 40)
        guard let tip = tracker.position(at: t.end + 44) else { return }
        arrowHead = [RouteTracker.offset(tip.coordinate, metres: 18, bearing: tip.bearing + 140), tip.coordinate, RouteTracker.offset(tip.coordinate, metres: 18, bearing: tip.bearing - 140)]
    }

    func update(_ l: CLLocation) {
        if phase == .arrived, onward != nil, l.speed > 5, let d = destination, (distance(to: d) ?? 0) > 150 { Task { await carryOn() }; return }
        guard phase == .driving, let fix = tracker.update(l.coordinate) else { return }
        if fix.offset > 50 {
            snapped = nil; snappedBearing = nil
            offCount += 1
            // Car parks are often well off the mapped road, so being close to the door counts as there.
            if let d = destination, (distance(to: d) ?? .infinity) < 60 { arrive(); return }
            // Only while moving, and not too often: Apple limits how many routes an app may ask for.
            if offCount >= 4, !rerouting, l.speed > 2, Date().timeIntervalSince(lastReroute) > 10 { lastReroute = Date(); Task { await reroute() } }
            return
        }
        offCount = 0
        snapped = fix.offset < 25 ? fix.coordinate : nil
        snappedBearing = fix.offset < 25 ? fix.bearing : nil
        remaining = max(0, tracker.total - fix.along)
        remainingTime = remaining * pace

        let i = turns.firstIndex { $0.end > fix.along + 8 } ?? turns.count - 1
        guard turns.indices.contains(i) else { return }
        passed = tracker.slice(from: fix.along - 1500, to: fix.along)
        if turn != turns[i] { aim(turns[i]) }
        turn = turns[i]; after = turns.indices.contains(i + 1) ? turns[i + 1] : nil
        toTurn = max(0, turns[i].end - fix.along)
        announce(i, speed: max(0, l.speed))

        if remaining < 35 { arrive(); return }
        if Date().timeIntervalSince(lastRefresh) > 120, !previewDrive, let d = destination {
            lastRefresh = Date()
            Task { if let t = await travelTime(to: d), phase == .driving, remaining > 0 { pace = t / remaining; remainingTime = t } }
        }
    }

    private func arrive() {
        speak?("You have arrived at \(destination?.name ?? "your destination").\(onward.map { " I'll carry on to \($0.name) when you drive off." } ?? "")")
        stopPreview()
        phase = .arrived
        guard onward == nil else { return }
        location.keepRunning(.directions, false)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            if let self, self.phase == .arrived { self.cancel() }
        }
    }

    /// Back on the way after a stop.
    func carryOn() async {
        guard let p = onward else { return }
        onward = nil
        await choose(p)
        if route != nil, destination == p, phase == .choosing { start() }
    }

    private func announce(_ i: Int, speed: Double) {
        let far = speed > 22 ? 2000.0 : 800, mid = speed > 22 ? 600.0 : 250, near = max(45, speed * 4)
        let text = Maneuver.spoken(turns[i].text)
        let stage: (String, String)? = toTurn <= near ? ("now", text) : toTurn <= mid ? ("mid", "In \(Maneuver.spokenDistance(toTurn)), \(text)")
            : toTurn <= far && toTurn > mid * 1.8 ? ("far", "In \(Maneuver.spokenDistance(toTurn)), \(text)") : nil
        guard let (k, line) = stage, spokenStages.insert("\(i)\(k)").inserted else { return }
        // The final "now" would talk over the arrival message.
        if k == "now", i == turns.count - 1 { return }
        speak?(line)
    }

    private func reroute() async {
        guard let d = destination else { return }
        rerouting = true
        defer { rerouting = false }
        if let r = try? await directions(to: d, alternatives: false).first, phase == .driving {
            routes = [r]; selected = 0
            begin(r)
        } else { offCount = 0 }
    }

    /// Drives the route on screen, so directions can be tried from the couch.
    private func runPreview() {
        var along = 0.0, v = 0.0
        // Keep to a believable speed for these roads: Apple's own average, plus some for open stretches.
        let top = max(12, min(29, 1.6 / max(pace, 0.01)))
        sim = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.phase == .driving else { return }
                let braking = self.toTurn < 90 && self.turn != nil
                let target = braking ? 8.0 : min(top, 13.5 + self.toTurn / 120)
                v += max(-2.5, min(1.8, target - v))
                along = min(self.tracker.total, along + v)
                guard let p = self.tracker.position(at: along) else { return }
                self.previewSpeed = v * 3.6
                self.location.simulate(CLLocation(coordinate: p.coordinate, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                                                  course: p.bearing, speed: v, timestamp: Date()))
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: Extras

    /// The spot before the engine stopped, in case it was only a stall.
    @ObservationIgnored private var spotBefore: Place??

    /// Remembers where the car is. Without a recent, accurate position the last saved spot is kept.
    @discardableResult func saveParking() async -> Bool {
        guard let l = await location.fresh() else { return false }
        parked = Place(name: "Kluger", subtitle: "Parked \(Date().formatted(date: .abbreviated, time: .shortened))", latitude: l.coordinate.latitude, longitude: l.coordinate.longitude)
        return true
    }
    /// The engine stopped, so this is probably the spot.
    func engineStopped() async {
        let before = parked
        if await saveParking() { spotBefore = .some(before) }
    }
    /// It started again before the trip ended, so the car wasn't parked after all.
    func engineResumed() { if let b = spotBefore { parked = b; spotBefore = nil } }
    func tripEnded() { spotBefore = nil }

    func openInAppleMaps(_ p: Place, walking: Bool = false) {
        let m = MKMapItem(placemark: MKPlacemark(coordinate: p.coordinate))
        m.name = p.name
        m.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: walking ? MKLaunchOptionsDirectionsModeWalking : MKLaunchOptionsDirectionsModeDriving])
    }

    static func minutes(_ t: TimeInterval) -> String {
        let m = max(1, Int((t / 60).rounded()))
        let rest = m % 60, r = "\(rest) minute\(rest == 1 ? "" : "s")"
        return m < 60 ? r : "\(m / 60) hour\(m / 60 == 1 ? "" : "s")" + (rest == 0 ? "" : " " + r)
    }
    static func short(_ t: TimeInterval) -> String {
        let m = max(1, Int((t / 60).rounded()))
        return m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min"
    }
}
