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
                if app.obd.isLive, app.obd.trip.km > 0.05 { live }
                ForEach(app.trips.trips) { t in
                    Button { withAnimation { open = t } } label: {
                        HStack(spacing: 14) {
                            Text(t.summary.grade).font(.dial(21, .bold)).foregroundStyle(c.score(t.summary.score)).frame(width: 46)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.summary.start.formatted(.dateTime.weekday(.wide).day().month().hour().minute())).font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink)
                                Text("\(fmt(t.summary.km, 1)) km · \(Navigator.short(t.summary.duration))\(t.summary.economy.map { " · \(fmt($0, 1)) L/100 km" } ?? "")\(t.demo ? " · Demo" : "")").font(.system(size: 14)).foregroundStyle(c.dim)
                            }
                            Spacer(); Image(systemName: "chevron.right").foregroundStyle(c.dim)
                        }.padding(13).panel(17)
                    }.buttonStyle(Press())
                }
                if app.trips.trips.isEmpty && !(app.obd.isLive && app.obd.trip.km > 0.05) { EmptyNote(symbol: "road.lanes", title: "No trips yet", detail: "Drive with the adapter connected and each trip is scored and saved here, on this phone only.").frame(height: 280).panel() }
            }
        }
    }
    private var live: some View {
        let s = app.obd.trip
        return VStack(alignment: .leading, spacing: 11) {
            HStack { Text("This drive").font(.system(size: 18, weight: .semibold)).foregroundStyle(c.ink); Spacer(); Text("\(s.score)").font(.dial(22, .bold)).foregroundStyle(c.score(s.score)) }
            TripStats(s: s)
            if let i = s.issues.first { Label { Text("\(i.type.label): \(i.type.tip)").foregroundStyle(c.dim) } icon: { Image(systemName: i.type.symbol).foregroundStyle(c.amber) }.font(.system(size: 14)) }
        }.padding(15).panel()
    }
}

struct TripStats: View {
    @Environment(\.palette) private var c
    let s: TripSummary
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), alignment: .leading)], alignment: .leading, spacing: 11) {
            item("Distance", "\(fmt(s.km, 1)) km"); item("Time", Navigator.short(s.duration)); item("Fuel", "\(fmt(s.litres, 1)) L"); item("L/100 km", s.economy.map { fmt($0, 1) } ?? "–")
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
    var body: some View {
        let layout = tall ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if trip.path.count > 2 {
                Map {
                    MapPolyline(coordinates: trip.path).stroke(c.route, lineWidth: 5)
                    ForEach(Array(trip.events.enumerated()), id: \.offset) { _, e in if let la = e.lat, let lo = e.lon { Marker(e.type.label, systemImage: e.type.symbol, coordinate: .init(latitude: la, longitude: lo)).tint(c.needle) } }
                }.clipShape(.rect(cornerRadius: 22, style: .continuous))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    HStack { Text("Drive score \(trip.summary.score)").font(.system(size: 21, weight: .semibold)).foregroundStyle(c.ink); Spacer(); Button(action: close) { Image(systemName: "xmark").foregroundStyle(c.dim).frame(width: 44, height: 44) }.accessibilityLabel("Close") }
                    TripStats(s: trip.summary)
                    Text("Speed").font(.system(size: 14)).foregroundStyle(c.dim)
                    Sparkline(values: trip.samples.map(\.speed), color: c.amber).frame(height: 54)
                    ForEach(trip.summary.issues, id: \.type) { i in
                        HStack(alignment: .top, spacing: 11) { Image(systemName: i.type.symbol).foregroundStyle(c.amber).frame(width: 22); VStack(alignment: .leading, spacing: 2) { Text("\(i.type.label) ×\(i.count)").font(.system(size: 16, weight: .semibold)).foregroundStyle(c.ink); Text(i.type.tip).font(.system(size: 14)).foregroundStyle(c.dim) } }
                    }
                    ForEach(trip.summary.praise, id: \.self) { p in Label { Text(p).foregroundStyle(c.ink) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(c.good) }.font(.system(size: 15)) }
                    HStack {
                        if let u = trip.exportFile() { ShareLink(item: u) { Label("Export", systemImage: "square.and.arrow.up").font(.system(size: 16, weight: .semibold)).foregroundStyle(c.ink).padding(.horizontal, 16).frame(height: 46).background(c.raised, in: .capsule) } }
                        PillButton("Delete", "trash", tint: c.bad) { confirm = true }
                    }
                }.padding(16)
            }.panel()
        }.confirmationDialog("Delete this trip?", isPresented: $confirm, titleVisibility: .visible) { Button("Delete trip", role: .destructive) { app.trips.delete(trip); close() } }
    }
}
