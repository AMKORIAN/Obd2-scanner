import MapKit
import SwiftUI

struct TripsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    @State private var open: Trip?
    var body: some View {
        Group {
            if let t = open { TripDetail(trip: t) { withAnimation { open = nil } } } else { list }
        }.padding(10)
    }
    private var list: some View {
        ScrollView {
            VStack(spacing: 9) {
                if app.obd.isLive { live }
                DrivingAverage(trips: app.trips.trips)
                ForEach(app.trips.trips) { t in
                    Button { withAnimation { open = t } } label: {
                        HStack(spacing: 14) {
                            Text(t.summary.grade).font(.dial(21, .bold)).foregroundStyle(c.score(t.summary.score)).frame(width: 46)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.summary.start.formatted(.dateTime.weekday(.wide).day().month().hour().minute())).font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink)
                                Text("\(fmt(t.summary.km, 1)) km · \(Navigator.short(t.summary.duration))\(t.summary.economy.map { " · \(fmt($0, 1)) L/100 km" } ?? "")\(app.fuel.cost(litres: t.summary.litres, at: t.summary.start).map { " · \(money($0))" } ?? "")\(t.demo ? " · Demo" : "")").font(.system(size: 14)).foregroundStyle(c.dim)
                            }
                            Spacer(); Image(systemName: "chevron.right").foregroundStyle(c.dim)
                        }.padding(13).panel(17)
                    }.buttonStyle(Press())
                }
                if app.trips.trips.isEmpty && !app.obd.isLive { EmptyNote(symbol: "road.lanes", title: "No trips yet", detail: "Drive with the adapter connected and each trip is scored and saved here, on this phone only.").frame(height: 280).panel() }
            }
        }
    }
    private var live: some View {
        let s = app.obd.trip
        return VStack(alignment: .leading, spacing: 11) {
            HStack { Text("This drive").font(.system(size: 18, weight: .medium)).foregroundStyle(c.ink); Spacer(); Text("\(s.score)").font(.dial(22, .bold)).foregroundStyle(c.score(s.score)) }
            TripStats(s: s, cost: app.fuel.cost(litres: s.litres, at: s.start))
            if let q = s.quality, q.overall != nil { QualityBars(q: q, facts: false) }
            if let i = s.issues.first { Label { Text("\(i.type.label): \(i.type.tip)").foregroundStyle(c.dim) } icon: { Image(systemName: i.type.symbol).foregroundStyle(c.accent) }.font(.system(size: 14)) }
        }.padding(15).panel()
    }
}

/// Each part of the driving score and what it's based on.
struct QualityBars: View {
    @Environment(\.palette) private var c
    let q: DriveQuality; var facts = true
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: facts ? 260 : 150), spacing: 16, alignment: .top)], alignment: .leading, spacing: facts ? 13 : 9) {
            ForEach(DriveQuality.Part.allCases) { p in
                let s = q.score(p)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Image(systemName: p.symbol).font(.system(size: 14, weight: .light)).frame(width: 19)
                        Text(p.rawValue); Spacer(); Text(s.map(String.init) ?? "–").font(.dial(15))
                    }.font(.system(size: 15)).foregroundStyle(c.ink)
                    GeometryReader { g in Capsule().fill(c.raised); Capsule().fill(s.map(c.score) ?? .clear).frame(width: g.size.width * Double(s ?? 0) / 100) }.frame(height: 5)
                    if facts { Text(s == nil ? "Not enough to judge on this trip." : q.fact(p)).font(.system(size: 13)).foregroundStyle(c.dim).fixedSize(horizontal: false, vertical: true) }
                }.accessibilityElement(children: .combine)
            }
        }
    }
}

/// How the last ten scored trips went, longer ones counting for more.
struct DrivingAverage: View {
    @Environment(\.palette) private var c
    let trips: [Trip]
    var body: some View {
        let list = trips.filter { !$0.demo && $0.summary.quality?.overall != nil }.prefix(10)
        if list.count >= 3 {
            let km = list.reduce(0) { $0 + $1.summary.km }, mean = Int((list.reduce(0) { $0 + Double($1.summary.score) * $1.summary.km } / max(0.1, km)).rounded())
            let parts: [(p: DriveQuality.Part, s: Double)] = DriveQuality.Part.allCases.compactMap { p in
                let got = list.compactMap { t in t.summary.quality?.score(p).map { (Double($0), t.summary.km) } }
                let w = got.reduce(0) { $0 + $1.1 }
                return w > 0 ? (p, got.reduce(0) { $0 + $1.0 * $1.1 } / w) : nil
            }
            HStack(spacing: 14) {
                Text("\(mean)").font(.dial(30, .bold)).foregroundStyle(c.score(mean)).frame(minWidth: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your last \(list.count) scored trips").font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink)
                    if let a = parts.max(by: { $0.s < $1.s }), let b = parts.min(by: { $0.s < $1.s }), a.p != b.p {
                        Text("Strongest: \(a.p.rawValue.lowercased()). Most to gain: \(b.p.rawValue.lowercased()) (\(Int(b.s.rounded()))).").font(.system(size: 14)).foregroundStyle(c.dim)
                    }
                }
                Spacer(minLength: 0)
            }.padding(13).panel(17)
        }
    }
}

struct TripStats: View {
    @Environment(\.palette) private var c
    let s: TripSummary; var cost: Double?
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), alignment: .leading)], alignment: .leading, spacing: 11) {
            item("Distance", "\(fmt(s.km, 1)) km"); item("Time", Navigator.short(s.duration)); item("Fuel", "\(fmt(s.litres, 1)) L"); if let cost { item("Fuel cost", money(cost)) }; item("L/100 km", s.economy.map { fmt($0, 1) } ?? "–")
            item("Average", "\(Int(s.averageSpeed)) km/h"); item("Top speed", "\(Int(s.maxSpeed)) km/h"); if let z = s.best0to100 { item("0–100", "\(fmt(z, 1)) s") }
        }
    }
    private func item(_ l: String, _ v: String) -> some View { VStack(alignment: .leading, spacing: 1) { Text(l).font(.system(size: 13)).foregroundStyle(c.dim); Text(v).font(.dial(16)).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.7) } }
}

struct TripDetail: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    let trip: Trip, close: () -> Void
    @State private var confirm = false
    @State private var file: URL?
    @State private var exporting = false
    var body: some View {
        let layout = tall ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if trip.path.count > 2 {
                Map {
                    MapPolyline(coordinates: trip.path).stroke(c.route, lineWidth: 5)
                    ForEach(Array(trip.events.enumerated()), id: \.offset) { _, e in if let la = e.lat, let lo = e.lon { Marker(e.type.label, systemImage: e.type.symbol, coordinate: .init(latitude: la, longitude: lo)).tint(c.bad) } }
                }.clipShape(.rect(cornerRadius: 18, style: .continuous))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    HStack { Text("Drive score \(trip.summary.score)").font(.system(size: 21, weight: .medium)).foregroundStyle(c.ink); Spacer(); Button(action: close) { Image(systemName: "xmark").foregroundStyle(c.dim).frame(width: 44, height: 44) }.accessibilityLabel("Close") }
                    let cost = app.fuel.cost(litres: trip.summary.litres, at: trip.summary.start)
                    TripStats(s: trip.summary, cost: cost)
                    Text(cost == nil ? "Scan a petrol receipt in Fuel to see what trips cost." : "Fuel and cost are estimates, from the engine's sensors and the price on your last receipt before this trip.").font(.system(size: 13)).foregroundStyle(c.dim)
                    if let q = trip.summary.quality, q.overall != nil {
                        QualityBars(q: q)
                        if let p = q.toWorkOn { Label { Text("To improve \(p.rawValue.lowercased()): \(p.advice)").foregroundStyle(c.ink) } icon: { Image(systemName: "lightbulb").foregroundStyle(c.accent) }.font(.system(size: 15)) }
                        Text("Speed is judged against the warning you set in Settings, because the app doesn't know the signposted limit. Bends are judged by GPS.").font(.system(size: 13)).foregroundStyle(c.dim)
                    } else { Text(trip.summary.quality == nil ? "This trip was scored the old way, by counting harsh moments." : "Not enough readings to score this trip in detail.").font(.system(size: 13)).foregroundStyle(c.dim) }
                    Text("Speed").font(.system(size: 14)).foregroundStyle(c.dim)
                    Sparkline(values: trip.samples.map(\.speed), color: c.accent).frame(height: 54)
                    ForEach(trip.summary.issues, id: \.type) { i in
                        HStack(alignment: .top, spacing: 11) { Image(systemName: i.type.symbol).foregroundStyle(c.accent).frame(width: 22); VStack(alignment: .leading, spacing: 2) { Text("\(i.type.label) ×\(i.count)").font(.system(size: 16, weight: .medium)).foregroundStyle(c.ink); Text(i.type.tip).font(.system(size: 14)).foregroundStyle(c.dim) } }
                    }
                    ForEach(trip.summary.praise, id: \.self) { p in Label { Text(p).foregroundStyle(c.ink) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(c.good) }.font(.system(size: 15)) }
                    HStack {
                        if app.records.list.contains(where: { $0.id == trip.id }) { PillButton("Export", "square.and.arrow.up") { exporting = true } }
                        else if let u = file { ShareLink(item: u) { ButtonFace(title: "Export", symbol: "square.and.arrow.up") } }
                        PillButton("Delete", "trash", tint: c.bad) { confirm = true }
                    }
                }.padding(16)
            }.panel()
        }.task { file = trip.exportFile() }.confirmationDialog("Delete this trip?", isPresented: $confirm, titleVisibility: .visible) { Button("Delete trip", role: .destructive) { app.delete(trip); close() } } message: { Text("Its detailed sensor record is deleted too.") }
            .sheet(isPresented: $exporting) { ExportSheet(list: app.records.list.filter { $0.id == trip.id }).environment(app).environment(\.palette, c) }
    }
}
