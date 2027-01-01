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
    /// Off the route, with no new one yet. The old turn no longer applies.
    private(set) var offRoute = false
    /// The route begins behind the car.
    private(set) var turnAround = false
    /// No position, as in a tunnel, so the car's own speed is moving things along.
    private(set) var coasting = false
    /// Goes up whenever the position on the route moves, with or without GPS.
    private(set) var moves = 0
    struct Offer { let route: MKRoute, saves: TimeInterval, until: Date }
    private(set) var offer: Offer?
    private(set) var previewDrive = false
    /// Speed of the previewed drive in km/h, so the demo car can match it.
    private(set) var previewSpeed: Double?
    var parked: Place? = Store.load("parked", nil) { didSet { Store.save("parked", parked) } }

    @ObservationIgnored var speak: ((String) -> Void)?
    @ObservationIgnored private let location: LocationService
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let completer = MKLocalSearchCompleter()
    /// Metres a second from the car itself, when the adapter is connected.
    @ObservationIgnored var carSpeed: (() -> Double?)?
    @ObservationIgnored private var follower = RouteFollower(points: [])
    private var tracker: RouteTracker { follower.tracker }
    @ObservationIgnored private var pulse: Task<Void, Never>?
    @ObservationIgnored private var lastGood = Date()
    @ObservationIgnored private var lastSpeed = 0.0
    @ObservationIgnored private var lastTurn = -1
    @ObservationIgnored private var sayNext = false
    @ObservationIgnored private var failures = 0
    /// Changes with every new route, so the previewed drive knows to start from its beginning.
    @ObservationIgnored private var version = 0
    @ObservationIgnored private var turns: [Turn] = []
    @ObservationIgnored private var spokenStages: Set<String> = []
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
            let found = try await directions(to: p).sorted { $0.expectedTravelTime < $1.expectedTravelTime }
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

    private func directions(to p: Place, from start: CLLocationCoordinate2D? = nil, alternatives: Bool = true) async throws -> [MKRoute] {
        guard let me = start ?? location.location?.coordinate else { throw OBDError("No location yet") }
        let r = MKDirections.Request()
        r.source = MKMapItem(placemark: MKPlacemark(coordinate: me))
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
        passed = []; arrow = []; arrowHead = []; rerouting = false; offRoute = false; coasting = false; turnAround = false; offer = nil; pulse?.cancel(); query = ""; error = nil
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
        #if DEBUG
        missing = preview ? missNext : 0; missNext = 0
        #endif
        phase = .driving
        location.keepRunning(.directions, !preview)
        speak?("Starting route to \(d.name). \(Self.minutes(remainingTime)).")
        if preview { runPreview() } else if let l = location.location { update(l) }
    }

    private static func points(_ r: MKRoute) -> [CLLocationCoordinate2D] {
        let n = r.polyline.pointCount
        var pts = [CLLocationCoordinate2D](repeating: .init(), count: n)
        r.polyline.getCoordinates(&pts, range: NSRange(location: 0, length: n))
        return pts
    }

    private func begin(_ r: MKRoute) {
        let pts = Self.points(r), l = location.location
        turnAround = RouteChoice.needsTurn(start: RouteTracker(points: pts).position(at: 20)?.bearing, course: l?.course, speed: l?.speed ?? 0)
        follower = RouteFollower(points: pts, turnsAround: turnAround)
        version += 1
        // In MapKit a step's instruction happens at the END of that step's line.
        let whole = r.steps.reduce(0) { $0 + $1.distance }, scale = whole > 0 ? tracker.total / whole : 1
        var sum = 0.0, before = 0.0
        turns = r.steps.compactMap { s in
            sum += s.distance * scale
            guard !s.instructions.isEmpty else { return nil }
            // The end of the step's own line is exact; adding up rounded distances drifts on a long route.
            let n = s.polyline.pointCount
            let end = n > 0 ? tracker.along(s.polyline.points()[n - 1].coordinate, near: sum) ?? sum : sum
            before = max(before, min(tracker.total, end))
            return Turn(text: s.instructions, symbol: Maneuver.symbol(s.instructions), end: before)
        }
        spokenStages = []; lastRefresh = Date(); lastGood = Date(); lastTurn = -1
        offRoute = false; coasting = false; offer = nil
        pace = r.distance > 0 ? r.expectedTravelTime / r.distance : 0
        remaining = r.distance; remainingTime = r.expectedTravelTime
        turn = turns.first; after = turns.dropFirst().first; toTurn = turn?.end ?? 0
        passed = []; snapped = nil; snappedBearing = nil; aim(turn)
        keepTime()
    }

    /// Looks after the things that can't wait for a position: tunnels, and retrying when there was no signal.
    private func keepTime() {
        pulse?.cancel()
        pulse = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, self.phase == .driving else { return }
                if let o = self.offer, o.until < Date() { self.offer = nil }
                if !self.previewDrive { self.coast() }
            }
        }
    }

    private func coast() {
        let quiet = Date().timeIntervalSince(lastGood)
        guard quiet > 2.5, !offRoute else { return }
        // Without the adapter, the last speed is only a fair guess for a little while.
        guard let v = carSpeed?() ?? (quiet < 15 ? lastSpeed : nil), v > 0.5, let f = follower.coast(v) else { return }
        coasting = true
        show(f, speed: v)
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
        guard phase == .driving else { return }
        // In a tunnel iPhone falls back on phone masts, which can be a street or two out. The car's speed does better.
        if coasting, l.horizontalAccuracy > 50 { return }
        if l.horizontalAccuracy <= 100 { lastGood = Date(); coasting = false }
        let v = max(0, l.speed)
        lastSpeed = v
        guard let fix = follower.update(l.coordinate, accuracy: max(0, l.horizontalAccuracy), course: l.course >= 0 ? l.course : nil, speed: v, at: l.timestamp.timeIntervalSince1970) else { return }
        moves += 1
        switch follower.status {
        case .off:
            snapped = nil; snappedBearing = nil
            // Car parks are often well off the mapped road, so being close to the door counts as there.
            if let d = destination, (distance(to: d) ?? .infinity) < 60 { arrive(); return }
            offRoute = true; offer = nil; arrow = []; arrowHead = []
            // Apple limits how many routes an app may ask for, so each try without an answer waits a little longer.
            if !rerouting, v > 2, Date().timeIntervalSince(lastReroute) > min(20, 4 + Double(failures) * 4) { lastReroute = Date(); Task { await reroute() } }
        case .unsure:
            snapped = nil; snappedBearing = nil
            if let d = destination, fix.offset > 50, v < 5, (distance(to: d) ?? .infinity) < 60 { arrive() }
        case .joining:
            snapped = nil; snappedBearing = nil
            guideTurn(along: 0, extra: fix.offset, speed: v)
        case .on:
            if turnAround || offRoute { turnAround = false; offRoute = false }
            show(fix, speed: v)
        }
    }

    /// Everything that follows from being at this point of the route.
    private func show(_ fix: RouteTracker.Fix, speed v: Double) {
        moves += 1
        // Positions arrive a moment late and the map takes a second to glide there, so aim for where the car will be by then,
        // but never around a turn it may not have taken.
        let limit = turns.first { $0.end > fix.along - Self.taken }?.end ?? tracker.total
        let ahead = tracker.position(at: max(fix.along, min(limit, fix.along + v)))
        snapped = ahead?.coordinate ?? fix.coordinate
        snappedBearing = ahead?.bearing ?? fix.bearing
        remaining = max(0, tracker.total - fix.along)
        remainingTime = remaining * pace
        passed = tracker.slice(from: fix.along - 1500, to: max(fix.along, min(limit, fix.along + v)))
        guideTurn(along: fix.along, extra: 0, speed: v)
        if remaining < 35, !coasting { arrive(); return }
        if Date().timeIntervalSince(lastRefresh) > 120, !previewDrive, remaining > 1500 { lastRefresh = Date(); Task { await checkTraffic() } }
    }

    /// A turn counts as taken this many metres into the next road. At the corner itself the car may still be going straight on,
    /// and then the turn after it would be the wrong thing to show or say.
    private static let taken = 12.0

    /// How far ahead a place beside the road is: nil without a route to go by, and .infinity if the route doesn't pass it soon.
    func metresAhead(to c: CLLocationCoordinate2D) -> Double? {
        guard isDriving, follower.status == .on else { return nil }
        return tracker.along(c, near: follower.along + 400, within: 600, aside: 38).map { $0 - follower.along } ?? .infinity
    }

    private func guideTurn(along: Double, extra: Double, speed: Double) {
        let i = turns.firstIndex { $0.end > along - Self.taken } ?? turns.count - 1
        guard turns.indices.contains(i) else { return }
        if turn != turns[i] || arrow.isEmpty { aim(turns[i]) }
        turn = turns[i]; after = turns.indices.contains(i + 1) ? turns[i + 1] : nil
        toTurn = max(0, turns[i].end - along + extra)
        announce(i, speed: speed)
    }

    /// Brings the arrival time up to date with the traffic, and mentions another way if it's clearly quicker.
    private func checkTraffic() async {
        guard let d = destination, toTurn > 300 else { lastRefresh = Date().addingTimeInterval(-105); return }
        let n = version
        guard let found = try? await directions(to: d), n == version, phase == .driving, !offRoute, remaining > 0 else { return }
        let l = location.location
        let ours = found.first { RouteChoice.same(Self.points($0), as: tracker) }
        if let t = ours?.expectedTravelTime { pace = t / remaining; remainingTime = t }
        let others = found.filter { r in !RouteChoice.same(Self.points(r), as: tracker) && !RouteChoice.needsTurn(start: RouteTracker(points: Self.points(r)).position(at: 20)?.bearing, course: l?.course, speed: l?.speed ?? 0) }
        guard let best = others.min(by: { $0.expectedTravelTime < $1.expectedTravelTime }), RouteChoice.isFaster(best.expectedTravelTime, than: remainingTime) else { return }
        let saves = remainingTime - best.expectedTravelTime
        offer = Offer(route: best, saves: saves, until: Date().addingTimeInterval(45))
        speak?("There's another way that saves about \(Self.minutes(saves))\(best.hasTolls && route?.hasTolls != true ? ", with a toll" : "").")
    }
    func takeOffer() {
        guard let o = offer, phase == .driving else { return }
        routes = [o.route]; selected = 0; sayNext = true
        begin(o.route)
        if let l = location.location { update(l) }
    }
    func dropOffer() { offer = nil }

    private func arrive() {
        speak?("You have arrived at \(destination?.name ?? "your destination").\(onward.map { " I'll carry on to \($0.name) when you drive off." } ?? "")")
        stopPreview()
        pulse?.cancel(); offRoute = false; coasting = false; offer = nil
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
        if turnAround {
            if spokenStages.insert("around").inserted { speak?("Turn around when it's safe.") }
            return
        }
        let far = speed > 22 ? 2000.0 : 800, mid = speed > 22 ? 600.0 : 250, near = max(45, speed * 4)
        var text = Maneuver.spoken(turns[i].text)
        // Two turns close together have to be known together, to be in the right lane.
        if let n = after, i + 1 < turns.count - 1, n.end - turns[i].end < max(120, speed * 8) { text += ", then " + Maneuver.spoken(n.text).lowercasedFirst }
        let moved = lastTurn >= 0 && i > lastTurn
        lastTurn = i
        let ahead = "In \(Maneuver.spokenDistance(toTurn)), \(text)"
        let stage: (String, String)? = toTurn <= near ? ("now", text) : toTurn <= mid ? ("mid", ahead)
            : toTurn <= far && toTurn > mid * 1.8 ? ("far", ahead) : nil
        guard let (k, line) = stage else {
            // After a change of route, say what's next whatever the distance. After a turn, say how long to settle in for.
            if sayNext {
                sayNext = false; speak?(ahead)
                // Said just now, so not again in a moment.
                spokenStages.insert("\(i)far")
                if toTurn < mid * 1.5 { spokenStages.insert("\(i)mid") }
            } else if moved, toTurn > 1500 { speak?("Continue for \(Maneuver.spokenDistance(toTurn)).") }
            return
        }
        sayNext = false
        guard spokenStages.insert("\(i)\(k)").inserted else { return }
        // The final "now" would talk over the arrival message.
        if k == "now", i == turns.count - 1 { return }
        speak?(line)
    }

    /// A new way from here. Apple isn't told which way the car is pointing, so it likes to send it back to the missed turn.
    /// Asking from a little further up the road as well finds ways that simply carry on.
    private func reroute() async {
        guard let d = destination, let l = location.location else { return }
        rerouting = true
        defer { rerouting = false }
        let n = version, v = max(0, l.speed), course = l.course
        var found: [(route: MKRoute, cost: Double)] = []
        func add(_ list: [MKRoute], extra: Double, onlyAhead: Bool) {
            for r in list {
                let t = RouteTracker(points: Self.points(r))
                let back = RouteChoice.needsTurn(start: t.position(at: 20)?.bearing, course: course, speed: v)
                if onlyAhead, back { continue }
                found.append((r, RouteChoice.cost(seconds: r.expectedTravelTime + extra, needsTurn: back)))
            }
        }
        if v > 4, course >= 0 {
            let gap = min(180, max(50, v * 5)), up = RouteTracker.offset(l.coordinate, metres: gap, bearing: course)
            async let here = try? directions(to: d)
            async let there = try? directions(to: d, from: up)
            let (a, b) = await (here, there)
            add(a ?? [], extra: 0, onlyAhead: false)
            // If the nearest road to that spot isn't the one the car is on, it's no use.
            add((b ?? []).filter { Self.points($0).first.map { RouteTracker.metres($0, up) < 30 } ?? false }, extra: gap / v, onlyAhead: true)
        } else { add((try? await directions(to: d)) ?? [], extra: 0, onlyAhead: false) }
        guard n == version, phase == .driving, destination == d else { return }
        // Back on the old route while asking: nothing to change.
        if follower.status == .on { offRoute = false; return }
        guard let best = found.min(by: { $0.cost < $1.cost })?.route else { failures += 1; return }
        failures = 0
        routes = [best]; selected = 0; sayNext = true
        begin(best)
        if let now = location.location { update(now) }
    }

    /// Drives the route on screen, so directions can be tried from the couch.
    private func runPreview() {
        var along = 0.0, v = 0.0
        // Keep to a believable speed for these roads: Apple's own average, plus some for open stretches.
        let top = max(12, min(29, 1.6 / max(pace, 0.01)))
        var seen = version
        sim = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.phase == .driving else { return }
                if seen != self.version { seen = self.version; along = 0 }
                #if DEBUG
                if self.missing > 0, let t = self.turn, self.toTurn < 30, t != self.turns.last, let p = self.tracker.position(at: max(0, t.end - 15)) {
                    // Straight on past the turn until there's a new route, as a driver who missed it would.
                    self.missing -= 1
                    let old = self.version
                    for i in 1...40 where old == self.version && self.phase == .driving && !Task.isCancelled {
                        self.location.simulate(CLLocation(coordinate: RouteTracker.offset(p.coordinate, metres: Double(i) * 13, bearing: p.bearing), altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5, course: p.bearing, speed: 13, timestamp: Date()))
                        if self.offRoute, self.missedFor == nil { self.missedFor = i }
                        try? await Task.sleep(for: .seconds(1))
                    }
                    continue
                }
                #endif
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

    #if DEBUG
    /// For the tests: how many turns the next previewed drive should miss, and how many seconds it took to notice.
    @ObservationIgnored var missNext = 0
    @ObservationIgnored private var missing = 0
    @ObservationIgnored var missedFor: Int?
    /// Each left or right turn with how much the line really bends there, to check the turns are in the right places.
    var bends: [(text: String, bend: Double)] {
        turns.dropLast().compactMap { t in
            guard let a = tracker.position(at: t.end - 25)?.bearing, let b = tracker.position(at: t.end + 25)?.bearing else { return nil }
            return (t.text, (b - a + 540).truncatingRemainder(dividingBy: 360) - 180)
        }
    }
    #endif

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

    /// Hands the trip to the Google Maps app or, if it isn't installed, to its website.
    func openInGoogleMaps(_ p: Place) {
        let to = "\(p.latitude),\(p.longitude)"
        guard let app = URL(string: "comgooglemaps://?daddr=\(to)&directionsmode=driving"), let web = URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(to)&travelmode=driving") else { return }
        UIApplication.shared.open(UIApplication.shared.canOpenURL(app) ? app : web)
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
