import Foundation

/// Adds up the car's kilometres from its trips. A trip is counted once, however often it's offered.
struct Odometer: Codable, Equatable {
    private(set) var reading: Double
    /// When the reading was last known for certain. Only driving after this is added.
    private(set) var setAt: Date
    /// True when the last certain reading came from the car itself rather than being typed in.
    private(set) var fromCar: Bool
    private var counted: [UUID] = []
    /// The trip under way when the reading was set, and how much of it the reading already covers.
    private var partTrip: UUID?, partKm = 0.0

    init(_ km: Double, at: Date = Date(), fromCar: Bool = false, during trip: UUID? = nil, tripKm: Double = 0) {
        reading = km; setAt = at; self.fromCar = fromCar; partTrip = trip; partKm = tripKm
    }

    /// Returns true if the trip changed the reading.
    @discardableResult mutating func add(trip: UUID, km: Double, ended: Date) -> Bool {
        guard ended > setAt, !counted.contains(trip) else { return false }
        counted.append(trip)
        let extra = trip == partTrip ? km - partKm : km
        guard extra > 0 else { return false }
        reading += extra
        return true
    }
}

struct ServiceItem: Identifiable { let id: String, name: String, every: Double; var note: String?
    static let all = [ServiceItem(id: "oil", name: "Engine oil and filter (5W-30)", every: 10_000), ServiceItem(id: "belt", name: "Timing belt and water pump", every: 150_000, note: "This V6 has a belt, not a chain"),
                      ServiceItem(id: "plugs", name: "Spark plugs (iridium)", every: 100_000), ServiceItem(id: "air", name: "Engine air filter", every: 40_000), ServiceItem(id: "cabin", name: "Cabin filter", every: 20_000),
                      ServiceItem(id: "coolant", name: "Coolant (Toyota Super Long Life)", every: 80_000), ServiceItem(id: "atf", name: "Automatic transmission fluid", every: 60_000), ServiceItem(id: "brake", name: "Brake fluid", every: 40_000),
                      ServiceItem(id: "throttle", name: "Throttle body clean", every: 40_000), ServiceItem(id: "drivebelt", name: "Drive belt check", every: 40_000)]
}

enum ServiceReminder {
    struct Due: Equatable { let id: String, name: String, left: Double }
    static let warnKm = 500.0

    /// Items close to due or overdue that haven't been mentioned in the last day. Items without a recorded service are left alone.
    static func due(odometer: Double?, serviced: [String: Double], told: [String: Date], now: Date = Date()) -> [Due] {
        guard let o = odometer else { return [] }
        return ServiceItem.all.compactMap { i in
            guard let last = serviced[i.id] else { return nil }
            let left = i.every - (o - last)
            guard left <= warnKm, now.timeIntervalSince(told[i.id] ?? .distantPast) >= 86_400 else { return nil }
            return Due(id: i.id, name: i.name.components(separatedBy: " (")[0], left: left)
        }.sorted { $0.left < $1.left }
    }
    static func text(_ list: [Due]) -> (title: String, detail: String)? {
        guard let f = list.first else { return nil }
        func one(_ d: Due) -> String { d.left < 0 ? "overdue by \(Int(-d.left).formatted()) km" : "due in \(Int(d.left).formatted()) km" }
        if list.count == 1 { return ("\(f.name) \(f.left < 0 ? "is overdue" : "is nearly due")", one(f).prefix(1).uppercased() + one(f).dropFirst() + ", going by your estimated odometer.") }
        return ("\(list.count) service items need attention", list.map { "\($0.name): \(one($0))" }.joined(separator: ". ") + ".")
    }
}
