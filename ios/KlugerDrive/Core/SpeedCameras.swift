import CoreLocation

struct SpeedCamera: Decodable, Equatable {
    let la: Double, lo: Double
    /// At traffic lights. It watches the speed on green as well.
    let red: Bool
    let school: Bool
    let road: String, place: String
    var coordinate: CLLocationCoordinate2D { .init(latitude: la, longitude: lo) }
    var name: String { red ? "Red-light speed camera" : "Speed camera" }
    struct File: Decodable { let date: Int; let cameras: [SpeedCamera] }
}

/// Spots a fixed camera up the road. It warns once for each approach.
struct CameraWatch {
    struct Ahead: Equatable { let camera: SpeedCamera; var metres: Double }
    private(set) var ahead: Ahead?
    private var passed: (camera: SpeedCamera, at: Double)?, doubt = 0

    /// How far off to start: about 18 seconds, but never late and never absurdly early.
    static func reach(_ speed: Double) -> Double { min(700, max(250, speed * 18)) }

    /// `along` gives the distance to a camera by the route being followed: nil with no route, and .infinity if it isn't on it.
    /// Returns the camera the first time it's seen.
    mutating func update(_ c: CLLocationCoordinate2D, course: Double?, speed: Double, at t: Double, cameras: [SpeedCamera], limit: Int? = nil, along: (SpeedCamera) -> Double?) -> SpeedCamera? {
        guard let course, speed > 3 else { return nil }   // Waiting at the lights keeps the warning up.
        var best: Ahead?
        for x in cameras {
            let d = RouteTracker.metres(c, x.coordinate)
            guard d < Self.reach(speed) + (ahead?.camera == x ? 100 : 0) else { continue }
            if let p = passed, p.camera == x, t - p.at < 90 { continue }
            let turn = RouteTracker.turn(course, RouteTracker.bearing(c, x.coordinate))
            var far = d
            if let a = along(x) {
                guard a.isFinite, a > -5, a < Self.reach(speed) + 150 else { continue }
                far = max(0, a)
            } else {
                // There are no traffic lights on a motorway, so that one is on a road beside or below it.
                if x.red, limit ?? 0 >= 90 || speed * 3.6 > 95 { continue }
                // Without a route, only what's close to straight on. A known one may drift off to the side as the road bends.
                let side = d * sin(min(turn, 90) * .pi / 180)
                guard turn < (ahead?.camera == x ? 60 : 30), side < (ahead?.camera == x ? 90 : 35) else { continue }
            }
            if far < best?.metres ?? .infinity { best = Ahead(camera: x, metres: far) }
        }
        if let b = best {
            let new = ahead?.camera != b.camera
            ahead = b; doubt = 0
            return new ? b.camera : nil
        }
        if let a = ahead {
            // Right at it the direction swings round, so close by means passed. Further away, give it a moment.
            doubt += 1
            if RouteTracker.metres(c, a.camera.coordinate) < 60 || doubt >= 3 { passed = (a.camera, t); ahead = nil; doubt = 0 }
        }
        return nil
    }
}
