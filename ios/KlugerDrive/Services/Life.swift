import Contacts
import CoreLocation
import EventKit
import SwiftUI

struct Person: Identifiable, Hashable { let id: String, name: String, numbers: [String]; var initials: String { name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined() } }

@MainActor @Observable final class ContactsService {
    private(set) var people: [Person] = []
    private(set) var status = CNContactStore.authorizationStatus(for: .contacts)
    @ObservationIgnored private let store = CNContactStore()

    func start() { if status != .notDetermined && status != .denied && status != .restricted { Task { await load() } } }
    func request() async {
        _ = try? await store.requestAccess(for: .contacts)
        status = CNContactStore.authorizationStatus(for: .contacts)
        await load()
    }
    private func load() async {
        let s = store
        people = await Task.detached {
            var out: [Person] = []
            let r = CNContactFetchRequest(keysToFetch: [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactOrganizationNameKey as CNKeyDescriptor])
            r.sortOrder = .userDefault
            try? s.enumerateContacts(with: r) { c, _ in
                let n = c.phoneNumbers.map(\.value.stringValue)
                let name = CNContactFormatter.string(from: c, style: .fullName) ?? c.organizationName
                if !n.isEmpty, !name.isEmpty { out.append(Person(id: c.identifier, name: name, numbers: n)) }
            }
            return out
        }.value
    }
    func find(_ text: String) -> Person? {
        let t = text.lowercased()
        return people.first { $0.name.lowercased() == t } ?? people.first { $0.name.lowercased().split(separator: " ").contains { $0 == t } }
            ?? people.first { $0.name.lowercased().contains(t) }
    }
}

enum Phone {
    @MainActor static func call(_ number: String) {
        let d = number.filter { $0.isNumber || "+*#".contains($0) }
        if let u = URL(string: "tel:\(d.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "+*"))) ?? d)") { UIApplication.shared.open(u) }
    }
}

struct Appointment: Identifiable { let id: String, title: String, start: Date, end: Date, allDay: Bool, location: String?, coordinate: CLLocationCoordinate2D?, color: Color }

@MainActor @Observable final class CalendarService {
    private(set) var events: [Appointment] = []
    private(set) var status = EKEventStore.authorizationStatus(for: .event)
    @ObservationIgnored private let store = EKEventStore()

    func start() { if status == .fullAccess { load() } }
    func request() async {
        _ = try? await store.requestFullAccessToEvents()
        status = EKEventStore.authorizationStatus(for: .event)
        load()
    }
    func load() {
        guard status == .fullAccess else { return }
        let from = Calendar.current.startOfDay(for: Date()), to = from.addingTimeInterval(86400 * 7)
        events = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil)).filter { $0.endDate > Date() }.prefix(40).map {
            Appointment(id: "\($0.eventIdentifier ?? "")\($0.startDate.timeIntervalSince1970)", title: $0.title ?? "Untitled", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay,
                        location: $0.location.flatMap { $0.isEmpty ? nil : $0.replacingOccurrences(of: "\n", with: ", ") }, coordinate: $0.structuredLocation?.geoLocation?.coordinate, color: Color(cgColor: $0.calendar.cgColor))
        }
    }
    var next: Appointment? { events.first { !$0.allDay && $0.end > Date() } }
}

struct Forecast {
    struct Hour: Identifiable { let date: Date, temp: Double, code: Int, rain: Int, day: Bool; var id: Date { date } }
    struct Day: Identifiable { let date: Date, low: Double, high: Double, code: Int, rain: Int; var id: Date { date } }
    let temp: Double, feels: Double, code: Int, wind: Double, isDay: Bool, hours: [Hour], days: [Day], place: String, fetched: Date

    static func text(_ c: Int) -> String {
        switch c {
        case 0: "Clear"
        case 1: "Mostly clear"
        case 2: "Partly cloudy"
        case 3: "Cloudy"
        case 45, 48: "Fog"
        case 51...57: "Drizzle"
        case 61, 63, 66: "Rain"
        case 65, 67, 82: "Heavy rain"
        case 71...77, 85, 86: "Snow"
        case 80, 81: "Showers"
        case 95...99: "Thunderstorms"
        default: "Unsettled"
        }
    }
    static func symbol(_ c: Int, day: Bool) -> String {
        switch c {
        case 0, 1: day ? "sun.max.fill" : "moon.stars.fill"
        case 2: day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...57: "cloud.drizzle.fill"
        case 65, 67, 82: "cloud.heavyrain.fill"
        case 61...66, 80, 81: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }
    /// "Rain likely around 4 pm", when there's something worth saying.
    var headsUp: String? {
        guard let h = hours.prefix(8).first(where: { $0.rain >= 55 }) else { return nil }
        return "Rain likely around \(h.date.formatted(.dateTime.hour()))"
    }
}

/// Weather from Open-Meteo, which is free and needs no account. Sends a position rounded to about 1 km.
@MainActor @Observable final class WeatherService {
    private(set) var forecast: Forecast?
    private(set) var failed = false
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var lastTry = Date.distantPast

    private struct Reply: Decodable {
        struct Current: Decodable { let temperature_2m, apparent_temperature, wind_speed_10m: Double; let weather_code, is_day: Int }
        struct Hourly: Decodable { let time: [Double]; let temperature_2m: [Double]; let weather_code, is_day: [Int]; let precipitation_probability: [Int?] }
        struct Daily: Decodable { let time: [Double]; let temperature_2m_max, temperature_2m_min: [Double]; let weather_code: [Int]; let precipitation_probability_max: [Int?] }
        let current: Current, hourly: Hourly, daily: Daily
    }

    func refresh(_ l: CLLocation, force: Bool = false) async {
        guard !busy, force || Date().timeIntervalSince(forecast?.fetched ?? .distantPast) > 1200, force || Date().timeIntervalSince(lastTry) > 60 else { return }
        busy = true; lastTry = Date()
        defer { busy = false }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [.init(name: "latitude", value: String(format: "%.2f", l.coordinate.latitude)), .init(name: "longitude", value: String(format: "%.2f", l.coordinate.longitude)),
                        .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,wind_speed_10m,is_day"),
                        .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,is_day"),
                        .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
                        .init(name: "timezone", value: "auto"), .init(name: "timeformat", value: "unixtime"), .init(name: "forecast_days", value: "7")]
        do {
            let (d, _) = try await URLSession.shared.data(from: c.url!)
            let r = try JSONDecoder().decode(Reply.self, from: d)
            let name = try? await CLGeocoder().reverseGeocodeLocation(l).first?.locality
            let hours = r.hourly.time.indices.map { i in Forecast.Hour(date: Date(timeIntervalSince1970: r.hourly.time[i]), temp: r.hourly.temperature_2m[i], code: r.hourly.weather_code[i],
                                                                       rain: r.hourly.precipitation_probability[i] ?? 0, day: r.hourly.is_day[i] == 1) }.filter { $0.date > Date().addingTimeInterval(-1800) }
            let days = r.daily.time.indices.map { i in Forecast.Day(date: Date(timeIntervalSince1970: r.daily.time[i]), low: r.daily.temperature_2m_min[i], high: r.daily.temperature_2m_max[i],
                                                                     code: r.daily.weather_code[i], rain: r.daily.precipitation_probability_max[i] ?? 0) }
            forecast = Forecast(temp: r.current.temperature_2m, feels: r.current.apparent_temperature, code: r.current.weather_code, wind: r.current.wind_speed_10m,
                                isDay: r.current.is_day == 1, hours: Array(hours.prefix(24)), days: days, place: (name ?? nil) ?? "Here", fetched: Date())
            failed = false
        } catch { failed = true }
    }
}
