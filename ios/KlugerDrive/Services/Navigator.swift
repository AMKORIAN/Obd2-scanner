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
    private(set) var routes: [MKRoute] = []
    private(set) var selected = 0
    private(set) var busy = false
    var error: String?

    private(set) var turn: Turn?
    private(set) var after: Turn?
    private(set) var toTurn = 0.0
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
        defer { busy = false }
        do {
            var items = try await MKLocalSearch(request: r).start().mapItems
            if let me = location.location { items.sort { me.distance(from: $0.placemark.location ?? me) < me.distance(from: $1.placemark.location ?? me) } }
            query = ""
            if items.count == 1, let only = items.first { await choose(Self.place(only)); return }
            results = Array(items.prefix(12)); resultsTitle = title
            phase = items.isEmpty ? .idle : .results
            if items.isEmpty { error = "Nothing found for \(title)." }
        } catch { self.error = "Couldn't search. Check your mobile signal." }
    }

    /// Finds the single best match, for voice requests.
    func bestMatch(_ text: String) async -> Place? {
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = text
        if let g = region { r.region = g }
        return try? await MKLocalSearch(request: r).start().mapItems.first.map(Self.place)
    }

    static func place(_ m: MKMapItem) -> Place {
        let p = m.placemark
        let sub = [p.thoroughfare.map { [p.subThoroughfare, $0].compactMap { $0 }.joined(separator: " ") }, p.locality].compactMap { $0 }.joined(separator: ", ")
        return Place(name: m.name ?? sub, subtitle: sub, latitude: p.coordinate.latitude, longitude: p.coordinate.longitude)
    }

    func distance(to p: Place) -> Double? { location.location?.distance(from: CLLocation(latitude: p.latitude, longitude: p.longitude)) }

    // MARK: Routes

    func choose(_ p: Place) async {
        destination = p; routes = []; selected = 0; phase = .choosing; error = nil
        busy = true
        defer { busy = false }
        do {
            let found = try await directions(to: p)
            guard destination == p else { return }
            routes = found
        } catch { self.error = "Apple Maps couldn't find a driving route there." }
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

    func cancel() {
        sim?.cancel(); sim = nil
        if previewDrive { previewDrive = false; previewSpeed = nil; location.simulate(nil) }
        phase = .idle; routes = []; results = []; destination = nil; turn = nil; after = nil; snapped = nil; snappedBearing = nil
        rerouting = false; query = ""; error = nil
        location.setBackground(false)
    }

    // MARK: Guidance

    func start(preview: Bool = false) {
        guard let r = route, let d = destination else { return }
        settings.remember(d)
        begin(r)
        previewDrive = preview
        phase = .driving
        location.setBackground(!preview)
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
    }

    func update(_ l: CLLocation) {
        guard phase == .driving, let fix = tracker.update(l.coordinate) else { return }
        if fix.offset > 50 {
            snapped = nil; snappedBearing = nil
            offCount += 1
            if offCount >= 4, !rerouting { Task { await reroute() } }
            return
        }
        offCount = 0
        snapped = fix.offset < 25 ? fix.coordinate : nil
        snappedBearing = fix.offset < 25 ? fix.bearing : nil
        remaining = max(0, tracker.total - fix.along)
        remainingTime = remaining * pace

        let i = turns.firstIndex { $0.end > fix.along + 8 } ?? turns.count - 1
        guard turns.indices.contains(i) else { return }
        turn = turns[i]; after = turns.indices.contains(i + 1) ? turns[i + 1] : nil
        toTurn = max(0, turns[i].end - fix.along)
        announce(i, speed: max(0, l.speed))

        if remaining < 35 {
            speak?("You have arrived at \(destination?.name ?? "your destination").")
            sim?.cancel(); location.setBackground(false)
            phase = .arrived
            return
        }
        if Date().timeIntervalSince(lastRefresh) > 120, !previewDrive, let d = destination {
            lastRefresh = Date()
            Task { if let t = await travelTime(to: d), phase == .driving, remaining > 0 { pace = t / remaining; remainingTime = t } }
        }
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

    func saveParking(announce: Bool = false) {
        guard !location.simulated, let l = location.location, l.horizontalAccuracy < 100 else { return }
        parked = Place(name: "Kluger", subtitle: "Parked \(Date().formatted(date: .abbreviated, time: .shortened))",
                       latitude: l.coordinate.latitude, longitude: l.coordinate.longitude)
        if announce { speak?("Parking spot saved.") }
    }

    func openInAppleMaps(_ p: Place, walking: Bool = false) {
        let m = MKMapItem(placemark: MKPlacemark(coordinate: p.coordinate))
        m.name = p.name
        m.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: walking ? MKLaunchOptionsDirectionsModeWalking : MKLaunchOptionsDirectionsModeDriving])
    }

    static func minutes(_ t: TimeInterval) -> String {
        let m = max(1, Int((t / 60).rounded()))
        return m < 60 ? "\(m) minute\(m == 1 ? "" : "s")" : "\(m / 60) hour\(m / 60 == 1 ? "" : "s") \(m % 60) minutes"
    }
    static func short(_ t: TimeInterval) -> String {
        let m = max(1, Int((t / 60).rounded()))
        return m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min"
    }
}
