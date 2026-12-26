import MapKit
import SwiftUI

/// The arrow that marks the car.
struct CarPuck: View {
    var body: some View {
        ZStack {
            Circle().fill(.white).shadow(color: .black.opacity(0.35), radius: 5, y: 2)
            Circle().fill(Color(hex: 0x3E6AE1)).padding(3)
            Image(systemName: "location.north.fill").font(.system(size: 19, weight: .bold)).foregroundStyle(.white).offset(y: -1)
        }.frame(width: 42, height: 42)
    }
}

/// The live Apple map, shared by Maps and the dashboard.
struct DriveMap: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var insets = EdgeInsets()
    var compact = false
    @Binding var following: Bool
    var satellite = false
    var flat = false
    @State private var camera: MapCameraPosition = .automatic
    @State private var feature: MapFeature?
    @State private var placed = false

    var body: some View {
        let nav = app.nav
        Map(position: $camera, selection: $feature) {
            ForEach(Array(nav.routes.enumerated()), id: \.offset) { i, r in
                if i != nav.selected, nav.phase == .choosing { MapPolyline(r.polyline).stroke(.gray.opacity(0.7), style: .init(lineWidth: 6, lineCap: .round, lineJoin: .round)) }
            }
            if let r = nav.route {
                MapPolyline(r.polyline).stroke(.white.opacity(0.9), style: .init(lineWidth: 11, lineCap: .round, lineJoin: .round)).mapOverlayLevel(level: .aboveLabels)
                MapPolyline(r.polyline).stroke(c.route, style: .init(lineWidth: 7, lineCap: .round, lineJoin: .round)).mapOverlayLevel(level: .aboveLabels)
            }
            if let d = nav.destination { Marker(d.name, systemImage: "flag.fill", coordinate: d.coordinate).tint(c.bad) }
            if nav.phase == .results { ForEach(Array(nav.results.enumerated()), id: \.offset) { i, m in Marker(m.name ?? "", monogram: Text("\(i + 1)"), coordinate: m.placemark.coordinate).tint(c.fill) } }
            if let p = nav.parked, !nav.isDriving, (nav.distance(to: p) ?? 0) > 40 { Marker("Kluger", systemImage: "car.fill", coordinate: p.coordinate).tint(Color(hex: 0x2B2E33)) }
            if !following, let l = app.location.location { Annotation("", coordinate: l.coordinate) { CarPuck().scaleEffect(0.8) } }
        }
        .mapStyle(satellite ? .hybrid(elevation: nav.isDriving ? .flat : .realistic, showsTraffic: true) : .standard(elevation: nav.isDriving ? .flat : .realistic, emphasis: nav.isDriving ? .muted : .automatic, showsTraffic: true))
        .mapFeatureSelectionDisabled { $0.kind != .pointOfInterest }
        .mapControls {}
        .safeAreaPadding(insets)
        .overlay {
            // While following, the camera moves and the arrow stays put, which keeps it smooth.
            if following, app.location.location != nil {
                CarPuck().scaleEffect(compact ? 0.82 : 1).rotationEffect(.degrees(flat ? heading : 0)).padding(insets).allowsHitTesting(false)
            }
        }
        .onMapCameraChange(frequency: .onEnd) { _ in if camera.positionedByUser { following = false } }
        .onChange(of: app.location.location) { track() }
        .onChange(of: following) { if following { track(quick: true) } }
        .onChange(of: flat) { track(quick: true) }
        .onChange(of: nav.phase) { _, p in phaseChanged(p) }
        .onChange(of: nav.routes) { if nav.phase == .choosing { showRoute() } }
        .onChange(of: feature) { _, f in
            guard let f else { return }
            Task { if let m = try? await MKMapItemRequest(feature: f).mapItem { await nav.choose(Navigator.place(m)) }; feature = nil }
        }
        .onAppear { if nav.phase == .choosing { showRoute() } else { track(quick: true) } }
    }

    private var heading: Double { (following ? app.nav.snappedBearing : nil) ?? app.location.course }

    private func track(quick: Bool = false) {
        guard following, let l = app.location.location else { return }
        let nav = app.nav, v = max(0, l.speed)
        let distance = nav.isDriving ? (compact ? 1000 : 900) + v * 32 : 1500 + v * 30
        // Straight down while driving: tilted, tall buildings hide the route just after a turn.
        let cam = MapCamera(centerCoordinate: nav.snapped ?? l.coordinate, distance: distance, heading: flat ? 0 : heading, pitch: flat || nav.isDriving ? 0 : 42)
        if !placed || quick { placed = true; withAnimation(.easeInOut(duration: placed ? 0.6 : 0)) { camera = .camera(cam) } }
        else { withAnimation(.linear(duration: 1.05)) { camera = .camera(cam) } }
    }
    private func phaseChanged(_ p: Navigator.Phase) {
        switch p {
        case .driving, .idle: following = true; track(quick: true)
        case .results: following = false; withAnimation(.easeInOut(duration: 0.7)) { camera = .automatic }
        case .choosing: following = false
        case .arrived: break
        }
    }
    private func showRoute() {
        guard let r = app.nav.route?.polyline.boundingMapRect else { return }
        following = false
        withAnimation(.easeInOut(duration: 0.8)) { camera = .rect(r.insetBy(dx: -r.width * 0.15, dy: -r.height * 0.15)) }
    }
}

struct MapsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    @State private var following = true
    @State private var satellite = false
    @State private var flat = false
    @FocusState private var typing: Bool

    var body: some View {
        let nav = app.nav
        GeometryReader { g in
            let side = min(330, g.size.width * 0.44)
            ZStack(alignment: .topLeading) {
                DriveMap(insets: tall ? EdgeInsets(top: nav.isDriving ? 300 : 0, leading: 0, bottom: nav.isDriving ? 70 : g.size.height * 0.42, trailing: 0)
                         : EdgeInsets(top: nav.isDriving ? 120 : 0, leading: side + 14, bottom: 0, trailing: 0), following: $following, satellite: satellite, flat: flat)
                    .ignoresSafeArea(edges: tall ? .top : [.top, .bottom, .trailing])
                if nav.isDriving || nav.phase == .arrived { driving(g.size, side) } else {
                    VStack(spacing: 0) {
                        if tall { Spacer(minLength: 0) }
                        panel.frame(maxWidth: tall ? .infinity : side, maxHeight: tall ? g.size.height * (typing ? 0.95 : 0.44) : .infinity, alignment: .top).panel(18).padding(10)
                    }
                }
                controls.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: tall ? .topTrailing : .trailing).padding(.trailing, 12).padding(.top, tall ? (nav.isDriving ? 150 : 12) : 0)
            }
        }
        .onChange(of: nav.phase) { typing = false }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            mapButton(following ? "location.fill" : "location", "Centre on the car", following) { following = true }
            mapButton(app.nav.isDriving ? (flat ? "location.north.line" : "location.north.line.fill") : flat ? "view.3d" : "view.2d", app.nav.isDriving ? (flat ? "Turn the map with the car" : "Keep north up") : flat ? "3D view" : "Flat view", false) { flat.toggle() }
            mapButton(satellite ? "map" : "globe.asia.australia.fill", satellite ? "Standard map" : "Satellite", false) { satellite.toggle() }
            mapButton(app.settings.voiceGuidance ? "speaker.wave.2.fill" : "speaker.slash.fill", "Spoken directions", false) { app.settings.voiceGuidance.toggle(); if !app.settings.voiceGuidance { app.speaker.stop() } }
        }.panel(16)
    }
    private func mapButton(_ s: String, _ label: String, _ on: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: s).font(.system(size: 18, weight: .regular)).foregroundStyle(on ? c.accent : c.ink).frame(width: 48, height: 48) }.buttonStyle(Press()).accessibilityLabel(label)
    }

    // MARK: Finding a place

    @ViewBuilder private var panel: some View {
        switch app.nav.phase {
        case .choosing: RouteChooser()
        case .results: ResultList()
        default: finder
        }
    }

    private var finder: some View {
        @Bindable var nav = app.nav
        return VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(c.dim)
                if app.typingLocked {
                    Button { app.voice.toggle() } label: { Text("Say where to").foregroundStyle(c.dim).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading) }.buttonStyle(Press())
                } else {
                    TextField("Where to?", text: $nav.query).focused($typing).submitLabel(.search).autocorrectionDisabled().onSubmit { Task { await nav.search(nav.query) } }.frame(minHeight: 48)
                }
                if nav.busy { ProgressView() }
                if !nav.query.isEmpty { Button { nav.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(c.dim).frame(width: 34, height: 44) }.accessibilityLabel("Clear") }
                else { Button { app.voice.toggle() } label: { Image(systemName: "mic").foregroundStyle(c.ink).frame(width: 34, height: 44) }.accessibilityLabel("Search by voice") }
            }.font(.system(size: 18)).padding(.horizontal, 13).background(c.raised, in: .rect(cornerRadius: 12, style: .continuous)).padding(10)
            if [.denied, .restricted].contains(app.location.authorization) {
                Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: { Text("Location is off, so the map can't follow you. Tap to turn it on in Settings.").font(.system(size: 14)).foregroundStyle(c.warn).multilineTextAlignment(.leading).padding(.horizontal, 14).padding(.bottom, 8).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(Press())
            }
            if let e = nav.error { Text(e).font(.system(size: 14)).foregroundStyle(c.bad).padding(.horizontal, 14).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if !nav.query.isEmpty {
                        ForEach(nav.completions, id: \.self) { r in
                            PlaceRow(symbol: r.subtitle == "Search Nearby" ? "magnifyingglass" : "mappin", title: r.title, detail: r.subtitle) { typing = false; Task { await nav.search(r) } }
                        }
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                quick("fuelpump", "Petrol", "petrol station"); quick("parkingsign", "Parking", "parking"); quick("cup.and.saucer", "Coffee", "coffee")
                                quick("fork.knife", "Food", "restaurant"); quick("cart", "Shops", "supermarket"); quick("wrench.and.screwdriver", "Mechanic", "car mechanic")
                            }.padding(.horizontal, 10).padding(.bottom, 6)
                        }
                        if let h = app.settings.home { PlaceRow(symbol: "house", title: "Home", detail: app.homeTime.map(Navigator.short) ?? h.subtitle) { Task { await nav.choose(h) } } }
                        if let w = app.settings.work { PlaceRow(symbol: "briefcase", title: "Work", detail: w.subtitle) { Task { await nav.choose(w) } } }
                        if let p = nav.parked, (nav.distance(to: p) ?? 0) > 60 { PlaceRow(symbol: "car.fill", title: "Walk to my Kluger", detail: p.subtitle) { nav.openInAppleMaps(p, walking: true) } }
                        ForEach(app.settings.saved) { p in PlaceRow(symbol: "star.fill", title: p.name, detail: p.subtitle) { Task { await nav.choose(p) } } }
                        ForEach(app.settings.recentPlaces.filter { !app.settings.saved.contains($0) }) { p in PlaceRow(symbol: "clock", title: p.name, detail: p.subtitle) { Task { await nav.choose(p) } } }
                        PlaceRow(symbol: "parkingsign.circle", title: "Save parking spot", detail: "Remember where the car is now") { nav.saveParking(announce: true) }
                    }
                }.padding(.bottom, 8)
            }.scrollDismissesKeyboard(.immediately)
        }
    }
    private func quick(_ s: String, _ t: String, _ q: String) -> some View { PillButton(t, s) { Task { await app.nav.search(q, title: t) } } }

    // MARK: Driving

    private func driving(_ size: CGSize, _ side: CGFloat) -> some View {
        let nav = app.nav
        return ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 8) {
                if nav.phase == .arrived {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("You've arrived", systemImage: "flag.checkered").font(.system(size: 24, weight: .medium))
                        Text(nav.destination?.name ?? "").font(.system(size: 17)).opacity(0.85)
                    }.foregroundStyle(c.ink).padding(18).frame(maxWidth: .infinity, alignment: .leading).panel()
                    PillButton("Done", filled: true) { nav.cancel() }
                } else { TurnCard() }
                Spacer(minLength: 0)
                if nav.isDriving { TripBar() }
            }.frame(maxWidth: tall ? .infinity : side)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            if let v = app.speed, !tall {
                VStack(spacing: -2) { Text("\(Int(v))").font(.dial(30)); Text("km/h").font(.system(size: 12)).foregroundStyle(c.dim) }
                    .foregroundStyle(v > app.settings.speedLimit ? c.bad : c.ink).frame(width: 88, height: 70).panel(18)
            }
        }.padding(10)
    }
}

struct PlaceRow: View {
    @Environment(\.palette) private var c
    let symbol: String, title: String, detail: String; let run: () -> Void
    var body: some View {
        Button(action: run) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 18, weight: .light)).foregroundStyle(c.ink).frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink).lineLimit(1)
                    if !detail.isEmpty { Text(detail).font(.system(size: 14)).foregroundStyle(c.dim).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 15).frame(minHeight: 54)
        }.buttonStyle(Press())
    }
}

struct TurnCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var small = false
    var body: some View {
        let nav = app.nav
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: small ? 10 : 15) {
                Image(systemName: nav.turn?.symbol ?? "arrow.up").font(.system(size: small ? 25 : 40, weight: .medium)).frame(width: small ? 32 : 50)
                VStack(alignment: .leading, spacing: 1) {
                    Text(nav.rerouting ? "Finding a new way" : Maneuver.distance(nav.toTurn)).font(.dial(small ? 19 : 28)).contentTransition(.numericText())
                    Text(nav.turn?.text ?? "Follow the route").font(.system(size: small ? 14 : 17, weight: .medium)).lineLimit(small ? 1 : 2).opacity(0.92)
                }
                Spacer(minLength: 0)
            }.padding(small ? 11 : 16)
            if !small, let a = nav.after {
                HStack(spacing: 8) { Text("Then"); Image(systemName: a.symbol).fontWeight(.bold); Text(a.text).lineLimit(1) }
                    .font(.system(size: 14)).padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).background(c.raised.opacity(0.7))
            }
        }
        .foregroundStyle(c.ink).background(c.panel).clipShape(.rect(cornerRadius: small ? 12 : 18, style: .continuous)).shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
}

struct TripBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        let nav = app.nav
        HStack(spacing: 0) {
            stat(clockText(nav.arrival), "arrive"); stat(short(nav.remainingTime), "min"); stat(km, "km")
            Button { nav.cancel() } label: { Image(systemName: "xmark").font(.system(size: 18, weight: .bold)).foregroundStyle(c.ink).frame(width: 52, height: 48).background(c.raised, in: .rect(cornerRadius: 10, style: .continuous)) }
                .buttonStyle(Press()).accessibilityLabel("End navigation")
        }.padding(8).panel(18)
    }
    private var km: String { app.nav.remaining >= 9950 ? "\(Int((app.nav.remaining / 1000).rounded()))" : String(format: "%.1f", app.nav.remaining / 1000) }
    private func short(_ t: TimeInterval) -> String { let m = max(1, Int((t / 60).rounded())); return m < 60 ? "\(m)" : "\(m / 60):\(String(format: "%02d", m % 60))" }
    private func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 0) { Text(v).font(.dial(19)).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.7); Text(l).font(.system(size: 13)).foregroundStyle(c.dim) }.frame(maxWidth: .infinity)
    }
}

struct ResultList: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        let nav = app.nav
        VStack(spacing: 0) {
            PanelHeader(title: nav.resultsTitle) { nav.close() }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(nav.results.enumerated()), id: \.offset) { i, m in
                        let p = Navigator.place(m)
                        Button { Task { await nav.choose(p) } } label: {
                            HStack(spacing: 12) {
                                Text("\(i + 1)").font(.dial(15)).foregroundStyle(.white).frame(width: 30, height: 30).background(c.fill, in: .circle)
                                VStack(alignment: .leading, spacing: 1) { Text(p.name).font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink); Text(p.subtitle).font(.system(size: 14)).foregroundStyle(c.dim) }.lineLimit(1)
                                Spacer(minLength: 0)
                                if let d = nav.distance(to: p) { Text(Maneuver.distance(d)).font(.system(size: 14)).foregroundStyle(c.dim) }
                            }.padding(.horizontal, 15).frame(minHeight: 56)
                        }.buttonStyle(Press())
                    }
                }.padding(.bottom, 8)
            }
        }
    }
}

struct PanelHeader: View {
    @Environment(\.palette) private var c
    let title: String, close: () -> Void
    var body: some View {
        HStack {
            Text(title).font(.system(size: 20, weight: .medium)).foregroundStyle(c.ink).lineLimit(1)
            Spacer()
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(c.dim).frame(width: 36, height: 36).background(c.raised, in: .circle).frame(width: 46, height: 46) }.buttonStyle(Press()).accessibilityLabel("Close")
        }.padding(.leading, 16).padding(.trailing, 7).padding(.top, 5)
    }
}

struct RouteChooser: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        let nav = app.nav
        VStack(spacing: 0) {
            PanelHeader(title: nav.destination?.name ?? "") { nav.close() }
            if nav.busy { HStack(spacing: 10) { ProgressView(); Text("Finding routes").foregroundStyle(c.dim) }.font(.system(size: 16)).padding(24) }
            if let e = nav.error { Text(e).font(.system(size: 15)).foregroundStyle(c.bad).padding(16) }
            ScrollView {
                VStack(spacing: 7) {
                    ForEach(Array(nav.routes.enumerated()), id: \.offset) { i, r in
                        Button { nav.select(i) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Navigator.short(r.expectedTravelTime)).font(.dial(19)).foregroundStyle(c.ink)
                                    Text("\(Maneuver.distance(r.distance)) via \(r.name)\(r.hasTolls ? " · Tolls" : "")").font(.system(size: 14)).foregroundStyle(c.dim).lineLimit(1)
                                    Text(fuel(r)).font(.system(size: 14)).foregroundStyle(c.dim)
                                }
                                Spacer()
                                Image(systemName: i == nav.selected ? "checkmark.circle.fill" : "circle").font(.system(size: 22)).foregroundStyle(i == nav.selected ? c.route : c.dim)
                            }.padding(12).background(i == nav.selected ? c.route.opacity(0.14) : c.raised, in: .rect(cornerRadius: 12, style: .continuous))
                        }.buttonStyle(Press())
                    }
                    if let d = nav.destination {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                if app.settings.saved.contains(d) { PillButton("Saved", "star.fill") { app.settings.saved.removeAll { $0 == d } } } else { PillButton("Save", "star") { app.settings.saved.append(d) } }
                                PillButton("Set as home", "house") { app.settings.home = d }
                                PillButton("Set as work", "briefcase") { app.settings.work = d }
                                PillButton("Apple Maps", "arrow.up.forward.app") { nav.openInAppleMaps(d) }
                            }
                        }
                    }
                }.padding(.horizontal, 10)
            }
            if nav.route != nil {
                HStack(spacing: 8) {
                    PillButton("Preview", "play.fill") { nav.start(preview: true) }
                    Button { nav.start() } label: { ButtonFace(title: "Start", filled: true, wide: true) }.buttonStyle(Press())
                }.padding(10)
            }
        }
    }
    private func fuel(_ r: MKRoute) -> String {
        let l = r.distance / 100_000 * app.settings.economy
        return String(format: "About %.1f L of petrol", l)
    }
}
