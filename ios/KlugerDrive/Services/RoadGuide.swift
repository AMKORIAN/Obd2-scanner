import CoreLocation
import SwiftUI

/// The speed limit here and the fixed cameras ahead, from Transport for NSW's open data. Works without a signal.
@MainActor @Observable final class RoadGuide {
    private(set) var limit: SpeedLimitFinder.Limit?
    private(set) var ahead: CameraWatch.Ahead?
    /// For the map.
    private(set) var nearby: [SpeedCamera] = []
    private(set) var zonesDate: Int?
    private(set) var camerasDate: Int?

    @ObservationIgnored var speak: ((String) -> Void)?
    /// Distance along the route to a point, if there is a route.
    @ObservationIgnored var along: ((CLLocationCoordinate2D) -> Double?)?
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private var zones: SpeedZones?
    @ObservationIgnored private var cameras: [SpeedCamera] = []
    @ObservationIgnored private var finder = SpeedLimitFinder()
    @ObservationIgnored private var watch = CameraWatch()
    @ObservationIgnored private var recent: [(t: Double, kmh: Int)] = []
    @ObservationIgnored private var overSince: Double?
    @ObservationIgnored private var told: (kmh: Int, at: Double)?
    @ObservationIgnored private var lookedFrom: CLLocationCoordinate2D?

    init(settings: Settings) { self.settings = settings }

    func start() {
        guard zones == nil else { return }
        Task {
            let (z, f) = await Task.detached(priority: .utility) { () -> (SpeedZones?, SpeedCamera.File?) in
                let z = Bundle.main.url(forResource: "speedzones", withExtension: "bin").flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }.flatMap(SpeedZones.init)
                let f = Bundle.main.url(forResource: "cameras", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(SpeedCamera.File.self, from: $0) }
                return (z, f)
            }.value
            zones = z; cameras = f?.cameras ?? []; zonesDate = z?.date; camerasDate = f?.date
        }
    }

    func update(_ l: CLLocation) {
        let t = l.timestamp.timeIntervalSince1970, course = l.course >= 0 ? l.course : nil, v = max(0, l.speed)
        if settings.showLimits, let zones {
            let now = finder.update(l.coordinate, accuracy: max(0, l.horizontalAccuracy), course: course, speed: v, at: l.timestamp, zones: zones)
            if let n = now, n.school, limit?.school != true, settings.roadAlerts { speak?("School zone. The limit is \(n.kmh).") }
            if now != limit { limit = now }
            if let n = now { recent.append((t, n.kmh)) }
            recent.removeAll { t - $0.t > 10 || $0.t > t }
            remind(v * 3.6, t)
        } else if limit != nil { limit = nil; recent = [] }

        guard !cameras.isEmpty else { return }
        if lookedFrom.map({ RouteTracker.metres($0, l.coordinate) > 1000 }) ?? true {
            lookedFrom = l.coordinate
            nearby = cameras.filter { RouteTracker.metres($0.coordinate, l.coordinate) < 3000 }
        }
        guard settings.roadAlerts else { if ahead != nil { ahead = nil; watch = CameraWatch() }; return }
        if let new = watch.update(l.coordinate, course: course, speed: v, at: t, cameras: nearby, limit: limit?.kmh, along: { [along] x in along?(x.coordinate) }) {
            speak?("\(new.name) ahead." + (limit.map { " The limit is \($0.kmh)." } ?? ""))
        }
        if watch.ahead != ahead { ahead = watch.ahead }
    }

    /// Once for each stretch, and only if it lasts.
    private func remind(_ kmh: Double, _ t: Double) {
        guard settings.limitVoice, let l = allowed else { overSince = nil; return }
        guard kmh > l + 5 else { overSince = nil; return }
        if overSince == nil { overSince = t }
        guard t - overSince! > 4, told?.kmh != Int(l) || t - (told?.at ?? 0) > 120 else { return }
        told = (Int(l), t)
        speak?("The limit is \(Int(l)).")
    }

    /// The highest limit of the last ten seconds, so slowing down into a lower zone isn't speeding.
    var allowed: Double? { limit == nil ? nil : recent.map { Double($0.kmh) }.max() ?? limit.map { Double($0.kmh) } }

    /// Above the limit here or the driver's own, whichever is lower.
    func isOver(_ kmh: Double?) -> Bool {
        guard let v = kmh else { return false }
        return v > settings.speedLimit || limit.map { v > Double($0.kmh) + 2 } ?? false
    }

    static func day(_ n: Int?) -> String? {
        guard let n, n > 0, let d = SchoolDays.sydney.date(from: DateComponents(year: n / 10_000, month: n / 100 % 100, day: n % 100)) else { return nil }
        return d.formatted(.dateTime.day().month(.wide).year())
    }
}

/// The round sign.
struct LimitSign: View {
    let limit: SpeedLimitFinder.Limit
    var size: CGFloat = 54
    var body: some View {
        Circle().fill(.white).overlay { Circle().strokeBorder(Color(hex: 0xD3202A), lineWidth: size * 0.12) }
            .overlay { Text("\(limit.kmh)").font(.system(size: size * (limit.kmh > 99 ? 0.33 : 0.42), weight: .bold)).monospacedDigit().foregroundStyle(.black) }
            .frame(width: size, height: size)
            .overlay(alignment: .bottom) {
                if limit.school || limit.variable {
                    Text(limit.school ? "School" : "Varies").font(.system(size: max(10, size * 0.2), weight: .bold)).foregroundStyle(.black).fixedSize().padding(.horizontal, 5).padding(.vertical, 1).background(Color(hex: 0xFFC629), in: .capsule).offset(y: 6)
                }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Speed limit \(limit.kmh)\(limit.school ? ", school zone" : limit.variable ? ", may vary" : "")")
    }
}

/// A camera coming up, with the distance left.
struct CameraChip: View {
    @Environment(AppModel.self) private var app
    var wide = false
    var body: some View {
        if let a = app.road.ahead {
            HStack(spacing: 9) {
                Image(systemName: a.camera.red ? "light.beacon.max.fill" : "camera.fill").font(.system(size: 18, weight: .semibold))
                VStack(alignment: .leading, spacing: 0) {
                    Text(a.camera.name).font(.system(size: 15, weight: .semibold))
                    Text(Maneuver.distance(a.metres)).font(.dial(15)).contentTransition(.numericText())
                }.lineLimit(1)
                if wide { Spacer(minLength: 0) }
                if let l = app.road.limit { LimitSign(limit: .init(kmh: l.kmh), size: 34) }
            }.foregroundStyle(.black).padding(.horizontal, 13).frame(maxWidth: wide ? .infinity : nil).frame(height: 46)
                .background(Color(hex: 0xFFB020), in: .rect(cornerRadius: 12, style: .continuous)).shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                .accessibilityElement(children: .combine)
        }
    }
}
