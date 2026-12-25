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

    /// Keeps directions talking with the screen off, only while navigating.
    func setBackground(_ on: Bool) {
        guard manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways else { return }
        manager.allowsBackgroundLocationUpdates = on
        manager.showsBackgroundLocationIndicator = on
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
        if authorization == .authorizedWhenInUse || authorization == .authorizedAlways { m.startUpdatingLocation() }
    }
    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}
