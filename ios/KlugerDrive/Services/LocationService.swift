import CoreLocation
import SwiftUI

@MainActor @Observable final class LocationService: NSObject, CLLocationManagerDelegate {
    private(set) var location: CLLocation?
    private(set) var course = 0.0
    private(set) var authorization = CLAuthorizationStatus.notDetermined
    /// True while a route preview is feeding positions instead of GPS.
    private(set) var simulated = false
    @ObservationIgnored var onUpdate: ((CLLocation) -> Void)?
    @ObservationIgnored private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        authorization = manager.authorizationStatus
    }

    func start() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { manager.startUpdatingLocation() }
    }

    /// Why location should keep running with the screen off. Each reason ends on its own.
    enum Need { case directions, trip, carAudio }
    private(set) var needs: Set<Need> = []

    func keepRunning(_ n: Need, _ on: Bool) {
        if on { needs.insert(n) } else { needs.remove(n) }
        applyBackground()
    }
    private func applyBackground() {
        guard manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways else { return }
        let on = !needs.isEmpty
        guard manager.allowsBackgroundLocationUpdates != on else { return }
        manager.allowsBackgroundLocationUpdates = on
        manager.showsBackgroundLocationIndicator = on
    }

    /// Where the phone is right now: a position no older than `age`, waiting a little for one if needed.
    func fresh(within age: TimeInterval = 30, wait: TimeInterval = 8) async -> CLLocation? {
        func good() -> CLLocation? { location.flatMap { !simulated && ParkingRule.usable(age: -$0.timestamp.timeIntervalSinceNow, accuracy: $0.horizontalAccuracy, limit: age) ? $0 : nil } }
        if let l = good() { return l }
        guard !simulated, authorization == .authorizedWhenInUse || authorization == .authorizedAlways else { return nil }
        // Starting over makes iOS report a new fix. In the background it might refuse to start again, so there the usual updates have to do.
        if UIApplication.shared.applicationState == .active { manager.stopUpdatingLocation() }
        manager.startUpdatingLocation()
        let end = Date().addingTimeInterval(wait)
        while Date() < end {
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return nil }
            if let l = good() { return l }
        }
        return nil
    }

    var gpsSpeed: Double? { location.flatMap { $0.speed >= 0 ? $0.speed * 3.6 : nil } }

    func simulate(_ l: CLLocation?) {
        simulated = l != nil
        if let l { accept(l) } else if let real = manager.location { accept(real) }
    }

    private func accept(_ l: CLLocation) {
        // Below walking pace GPS course is noise, so keep the last good heading.
        if l.course >= 0, l.speed > 1 { course = l.course }
        location = l
        onUpdate?(l)
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations ls: [CLLocation]) {
        guard !simulated, let l = ls.last, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 200 else { return }
        accept(l)
    }
    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        authorization = m.authorizationStatus
        if authorization == .authorizedWhenInUse || authorization == .authorizedAlways { m.startUpdatingLocation(); applyBackground() }
    }
    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}
