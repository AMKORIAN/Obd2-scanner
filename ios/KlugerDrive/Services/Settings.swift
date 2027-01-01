import SwiftUI
import CoreLocation

struct Place: Codable, Hashable, Identifiable {
    var name: String, subtitle: String, latitude: Double, longitude: Double
    var id: String { "\(name)|\(latitude)|\(longitude)" }
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

struct FavouriteContact: Codable, Hashable, Identifiable {
    var name: String, number: String
    var id: String { number }
}

/// Small Codable values kept in UserDefaults.
enum Store {
    static func load<T: Decodable>(_ key: String, _ fallback: T) -> T {
        guard let d = UserDefaults.standard.data(forKey: key), let v = try? JSONDecoder().decode(T.self, from: d) else { return fallback }
        return v
    }
    static func save<T: Encodable>(_ key: String, _ value: T) {
        if let d = try? JSONEncoder().encode(value) { UserDefaults.standard.set(d, forKey: key) }
    }
}

enum MusicSource: String, Codable, CaseIterable { case spotify = "Spotify", apple = "Apple Music" }

enum Appearance: String, Codable, CaseIterable { case auto = "Automatic", day = "Day", night = "Night" }

@MainActor @Observable final class Settings {
    var name = Store.load("name", "") { didSet { Store.save("name", name) } }
    var appearance = Store.load("appearance", Appearance.auto) { didSet { Store.save("appearance", appearance) } }
    var paint = Store.load("paint", Paint.silver) { didSet { Store.save("paint", paint) } }
    var musicSource = Store.load("musicSource", MusicSource.spotify) { didSet { Store.save("musicSource", musicSource) } }
    /// Identifies this app to Spotify. Not a password: Spotify shows it to anyone who signs in.
    var spotifyID = Store.load("spotifyID", "") { didSet { Store.save("spotifyID", spotifyID) } }
    var fuelKind = Store.load("fuelKind", FuelKind.u91) { didSet { Store.save("fuelKind", fuelKind) } }
    /// Starts the music whenever the phone joins the car's Bluetooth audio, even if the app was already open in the background.
    var playInCar = Store.load("playInCar", true) { didSet { Store.save("playInCar", playInCar) } }
    var autoPlay = Store.load("autoPlay", true) { didSet { Store.save("autoPlay", autoPlay) } }
    var speedLimit = Store.load("speedLimit", 110.0) { didSet { Store.save("speedLimit", speedLimit) } }
    /// Signposted limits, fixed cameras and school zones in NSW.
    var showLimits = Store.load("showLimits", true) { didSet { Store.save("showLimits", showLimits) } }
    var roadAlerts = Store.load("roadAlerts", true) { didSet { Store.save("roadAlerts", roadAlerts) } }
    var limitVoice = Store.load("limitVoice", false) { didSet { Store.save("limitVoice", limitVoice) } }
    var voiceGuidance = Store.load("voiceGuidance", true) { didSet { Store.save("voiceGuidance", voiceGuidance) } }
    var driveCoach = Store.load("driveCoach", false) { didSet { Store.save("driveCoach", driveCoach) } }
    var lockTyping = Store.load("lockTyping", true) { didSet { Store.save("lockTyping", lockTyping) } }
    var autoConnect = Store.load("autoConnect", true) { didSet { Store.save("autoConnect", autoConnect) } }
    var avoidTolls = Store.load("avoidTolls", false) { didSet { Store.save("avoidTolls", avoidTolls) } }
    var avoidHighways = Store.load("avoidHighways", false) { didSet { Store.save("avoidHighways", avoidHighways) } }
    var home: Place? = Store.load("home", nil) { didSet { Store.save("home", home) } }
    var work: Place? = Store.load("work", nil) { didSet { Store.save("work", work) } }
    var saved: [Place] = Store.load("saved", []) { didSet { Store.save("saved", saved) } }
    var recentPlaces: [Place] = Store.load("recentPlaces", []) { didSet { Store.save("recentPlaces", recentPlaces) } }
    var favourites: [FavouriteContact] = Store.load("favourites", []) { didSet { Store.save("favourites", favourites) } }
    /// Kept with the plain reading older versions used, so going back wouldn't lose it.
    var odo: Odometer? = Store.load("odometerCount", Odometer?.none) ?? Store.load("odometer", Double?.none).map { Odometer($0) } { didSet { Store.save("odometerCount", odo); Store.save("odometer", odo?.reading) } }
    var odometer: Double? { odo?.reading }
    /// When each service item was last mentioned.
    var serviceTold: [String: Date] = Store.load("serviceTold", [:]) { didSet { Store.save("serviceTold", serviceTold) } }
    var serviced: [String: Double] = Store.load("serviced", [:]) { didSet { Store.save("serviced", serviced) } }
    /// Litres in the tank, estimated from consumption when the car doesn't report a level.
    var tankLitres: Double? = Store.load("tankLitres", nil) { didSet { Store.save("tankLitres", tankLitres) } }
    var economy = Store.load("economy", 12.5) { didSet { Store.save("economy", economy) } }

    func remember(_ p: Place) {
        recentPlaces.removeAll { $0.id == p.id }
        recentPlaces.insert(p, at: 0)
        if recentPlaces.count > 12 { recentPlaces.removeLast() }
    }
}
