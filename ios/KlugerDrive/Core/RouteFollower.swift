import CoreLocation

/// Decides, fix by fix, whether the car is still on its route. Pure logic, so missed turns can be tested at a desk.
struct RouteFollower {
    enum Status: Equatable {
        /// Not at the start of the route yet, as when leaving a car park or just after a new route was found.
        case joining
        case on
        /// Something doesn't fit, but it's too early to say.
        case unsure
        case off
    }
    private(set) var tracker: RouteTracker
    private(set) var status = Status.joining
    private(set) var along = 0.0
    /// The route starts the other way, so the driver has to turn around first.
    let turnsAround: Bool
    private var doubt = 0, backwards = 0, closest = Double.infinity, leaving = 0
    private var last: Double?, nearing: Double?, toStart = Double.infinity

    init(points: [CLLocationCoordinate2D], turnsAround: Bool = false) { tracker = RouteTracker(points: points); self.turnsAround = turnsAround }

    /// `t` is in seconds. `course` is ignored at walking pace, where it's mostly noise.
    mutating func update(_ c: CLLocationCoordinate2D, accuracy: Double, course: Double?, speed: Double, at t: Double) -> RouteTracker.Fix? {
        let dt = last.map { min(5, max(0, t - $0)) } ?? 1
        last = t
        let way = speed > 3 && (course ?? -1) >= 0 ? course : nil
        guard let f = tracker.update(c, course: way, expected: status == .joining ? nil : along + speed * dt) else { return nil }
        let room = min(60, max(25, accuracy * 1.2 + 12))
        // Straight past a corner, the closest point is the corner itself. What counts is where the route goes from there.
        let runs = f.offset > 15 ? tracker.position(at: f.along + 15)?.bearing ?? f.bearing : f.bearing
        let bend = way.map { RouteTracker.turn($0, runs) } ?? 0

        if status == .joining {
            if f.offset <= room, bend < 100 { status = .on; along = f.along; doubt = 0; backwards = 0; return f }
            // That was some other piece, such as the way back along the same road. Keep looking from the start.
            tracker.move(to: 0)
            let d = tracker.points.first.map { RouteTracker.metres(c, $0) } ?? 0
            if nearing == nil || d < toStart - 3 { nearing = t; toStart = d }
            // Beside the route, going the wrong way and no longer getting closer to where it starts.
            if f.offset <= room { if t - nearing! > (turnsAround ? 25 : 6) { status = .off } }
            else {
                closest = min(closest, f.offset)
                leaving = speed > 3 && f.offset > closest + 60 ? leaving + 1 : 0
                if leaving >= 2 { status = .off }
            }
            return f
        }
        // A poor position says nothing either way.
        guard accuracy <= 65 else { return f }
        if f.offset > room { doubt += bend > 45 ? 2 : 1; backwards = 0 }
        else if f.offset > 15, bend > 50 { doubt += 1 }
        else if bend > 130, speed > 4 { backwards += 1; doubt = 0 }
        else { doubt = 0; backwards = 0; along = f.along }
        status = doubt >= 3 || backwards >= 4 ? .off : doubt + backwards > 0 ? .unsure : .on
        return f
    }

    /// Carries on by speed alone while there's no position. Stops short of the end: arriving isn't something to guess.
    mutating func coast(_ metres: Double) -> RouteTracker.Fix? {
        guard status == .on || status == .unsure else { return nil }
        along = min(max(along, tracker.total - 60), along + metres)
        last = nil
        tracker.move(to: along)
        return tracker.position(at: along).map { .init(along: along, offset: 0, coordinate: $0.coordinate, bearing: $0.bearing) }
    }
}

/// Choosing between ways to carry on.
enum RouteChoice {
    /// Turning around costs more than its minutes: it takes a safe place to do it. So it must save at least this much.
    static let turnAround = 120.0
    static func needsTurn(start: Double?, course: Double?, speed: Double) -> Bool {
        guard speed > 3, let s = start, let c = course, c >= 0 else { return false }
        return RouteTracker.turn(s, c) > 110
    }
    static func cost(seconds: Double, needsTurn: Bool) -> Double { seconds + (needsTurn ? turnAround : 0) }
    /// Worth mentioning only if it saves two minutes and a fair share of what's left.
    static func isFaster(_ other: Double, than now: Double) -> Bool { now - other >= max(120, now * 0.08) }
    /// True if `line` follows the route for nearly all of its length.
    static func same(_ line: [CLLocationCoordinate2D], as route: RouteTracker) -> Bool {
        guard line.count > 1 else { return false }
        let l = RouteTracker(points: line), spots = (0...24).compactMap { l.position(at: l.total * Double($0) / 24)?.coordinate }
        return spots.filter { route.distance(from: $0) < 60 }.count >= 23
    }
}
