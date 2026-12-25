import SwiftUI
import CoreLocation

struct TripSample: Codable, Hashable { var t: Double, speed: Double, rpm: Double, coolant: Double?, lat: Double?, lon: Double? }
struct TripEvent: Codable, Hashable { var t: Double, type: DriveEventType, lat: Double?, lon: Double? }
struct Trip: Codable, Identifiable, Hashable {
    var id = UUID()
    var summary: TripSummary, samples: [TripSample], events: [TripEvent], demo: Bool
    var path: [CLLocationCoordinate2D] { samples.compactMap { s in s.lat.flatMap { la in s.lon.map { .init(latitude: la, longitude: $0) } } } }

    var csv: String {
        "time,speed_kmh,rpm,coolant_c,latitude,longitude\n" + samples.map { s in
            [Date(timeIntervalSince1970: s.t).ISO8601Format(), String(format: "%.0f", s.speed), String(format: "%.0f", s.rpm),
             s.coolant.map { String(format: "%.0f", $0) } ?? "", s.lat.map { "\($0)" } ?? "", s.lon.map { "\($0)" } ?? ""].joined(separator: ",")
        }.joined(separator: "\n")
    }
    /// Writes the CSV to a temporary file so it can be shared.
    func exportFile() -> URL? {
        let u = FileManager.default.temporaryDirectory.appending(path: "Kluger trip \(summary.start.formatted(.iso8601.year().month().day().dateSeparator(.dash))).csv")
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
    @ObservationIgnored private let folder = URL.applicationSupportDirectory.appending(path: "Trips")

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        trips = files.compactMap { try? JSONDecoder().decode(Trip.self, from: Data(contentsOf: $0)) }.sorted { $0.summary.start > $1.summary.start }
    }

    func begin() { samples = []; events = []; active = true }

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

    func finish(_ s: TripSummary, demo: Bool) {
        guard active else { return }
        active = false
        guard s.km > 0.2 else { return }
        add(Trip(summary: s, samples: samples, events: events, demo: demo))
    }

    func add(_ t: Trip) {
        trips.insert(t, at: 0)
        if let d = try? JSONEncoder().encode(t) { try? d.write(to: file(t), options: .atomic) }
    }
    func delete(_ t: Trip) { trips.removeAll { $0.id == t.id }; try? FileManager.default.removeItem(at: file(t)) }
    private func file(_ t: Trip) -> URL { folder.appending(path: "\(t.id.uuidString).json") }
}
