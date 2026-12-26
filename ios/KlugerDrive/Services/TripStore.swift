import SwiftUI
import CoreLocation

struct TripSample: Codable, Hashable { var t: Double, speed: Double, rpm: Double, coolant: Double?, lat: Double?, lon: Double? }
struct TripEvent: Codable, Hashable { var t: Double, type: DriveEventType, lat: Double?, lon: Double? }
struct Trip: Codable, Identifiable, Hashable {
    var id = UUID()
    var summary: TripSummary, samples: [TripSample], events: [TripEvent], demo: Bool
    /// True for a drive that was cut off and picked up at the next launch.
    var recovered: Bool?
    /// How the engine looked over this trip. Missing on older trips and on demo drives.
    var health: TripHealth?
    var path: [CLLocationCoordinate2D] { samples.compactMap { s in s.lat.flatMap { la in s.lon.map { .init(latitude: la, longitude: $0) } } } }

    var csv: String {
        "time,speed_kmh,rpm,coolant_c,latitude,longitude\n" + samples.map { s in
            [RecordExport.stamp(Date(timeIntervalSince1970: s.t), "yyyy-MM-dd HH:mm:ss"), String(format: "%.0f", s.speed), String(format: "%.0f", s.rpm),
             s.coolant.map { String(format: "%.0f", $0) } ?? "", s.lat.map { "\($0)" } ?? "", s.lon.map { "\($0)" } ?? ""].joined(separator: ",")
        }.joined(separator: "\n")
    }
    /// Writes the CSV to a temporary file so it can be shared.
    func exportFile() -> URL? {
        let u = FileManager.default.temporaryDirectory.appending(path: "Kluger trip \(RecordExport.stamp(summary.start, "yyyy-MM-dd HH.mm")).csv")
        return (try? Data(csv.utf8).write(to: u)).map { u }
    }
}

/// Trips live in one JSON file each, on this phone only.
@MainActor @Observable final class TripStore {
    private(set) var trips: [Trip] = []
    @ObservationIgnored var location: (() -> CLLocation?)?
    @ObservationIgnored private var samples: [TripSample] = []
    @ObservationIgnored private var events: [TripEvent] = []
    @ObservationIgnored private var active = false
    @ObservationIgnored private(set) var current = UUID()
    /// Called when a drive has been saved.
    @ObservationIgnored var onSaved: (() -> Void)?
    @ObservationIgnored private let folder: URL
    /// The drive under way. It shares its id with the finished trip, so the two can never both count.
    private var draft: URL { folder.appending(path: "Unfinished.tripdraft") }
    static let minimumKm = 0.2

    init(folder: URL = .applicationSupportDirectory.appending(path: "Trips")) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        trips = files.filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder().decode(Trip.self, from: Data(contentsOf: $0)) }.sorted { $0.summary.start > $1.summary.start }
        recover()
    }

    /// Real trips with a health record, oldest first.
    var healthPoints: [HealthPoint] {
        #if DEBUG
        if let p = pretend { return p }
        #endif
        return trips.reversed().compactMap { t in t.demo ? nil : t.health.map { HealthPoint(id: t.id, date: t.summary.start, km: t.summary.km, health: $0) } }
    }
    #if DEBUG
    /// Made-up history for the automated screenshots. Never saved.
    var pretend: [HealthPoint]?
    #endif

    private func recover() {
        guard let d = try? Data(contentsOf: draft) else { return }
        if var t = try? JSONDecoder().decode(Trip.self, from: d), t.summary.km > Self.minimumKm, !trips.contains(where: { $0.id == t.id }) {
            t.recovered = true
            guard write(t) else { return }   // Keep the draft and try again next time.
            trips.append(t); trips.sort { $0.summary.start > $1.summary.start }
        }
        try? FileManager.default.removeItem(at: draft)
    }

    func begin() { samples = []; events = []; active = true; current = UUID() }

    /// Writes the drive so far. Called about once a minute and when the app leaves the screen.
    func checkpoint(_ s: TripSummary, demo: Bool, health: TripHealth? = nil) {
        guard active, s.km > Self.minimumKm, let d = try? JSONEncoder().encode(Trip(id: current, summary: s, samples: samples, events: events, demo: demo, health: health)) else { return }
        try? d.write(to: draft, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func sample(_ r: Readings, trip: TripSummary) {
        let now = Date().timeIntervalSince1970
        guard active, let s = r["speed"], let rpm = r["rpm"], rpm > 300, now - (samples.last?.t ?? 0) >= 2 else { return }
        let l = location?()?.coordinate
        samples.append(TripSample(t: now, speed: s, rpm: rpm, coolant: r["coolant"], lat: l?.latitude, lon: l?.longitude))
    }

    func mark(_ e: DriveEventType) {
        guard active else { return }
        let l = location?()?.coordinate
        events.append(TripEvent(t: Date().timeIntervalSince1970, type: e, lat: l?.latitude, lon: l?.longitude))
    }

    func finish(_ s: TripSummary, demo: Bool, health: TripHealth? = nil) {
        guard active else { return }
        active = false
        guard s.km > Self.minimumKm else { try? FileManager.default.removeItem(at: draft); return }
        let t = Trip(id: current, summary: s, samples: samples, events: events, demo: demo, health: health)
        trips.insert(t, at: 0)
        // The draft goes only once the real file is safely there.
        if write(t) { try? FileManager.default.removeItem(at: draft) } else { checkpoint(t) }
        onSaved?()
    }
    private func checkpoint(_ t: Trip) { if let d = try? JSONEncoder().encode(t) { try? d.write(to: draft, options: .atomic) } }

    private func write(_ t: Trip) -> Bool {
        guard let d = try? JSONEncoder().encode(t) else { return false }
        return (try? d.write(to: file(t), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
    }
    func delete(_ t: Trip) { trips.removeAll { $0.id == t.id }; try? FileManager.default.removeItem(at: file(t)) }
    private func file(_ t: Trip) -> URL { folder.appending(path: "\(t.id.uuidString).json") }
}
