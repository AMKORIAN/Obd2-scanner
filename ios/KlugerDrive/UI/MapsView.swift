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
    @Environment(\.calm) private var calm
    @Environment(\.tall) private var tall
    var insets = EdgeInsets()
    @Binding var following: Bool
    /// Counts taps on the zoom buttons: up is closer, down is further away.
    var zoomSteps = 0
    var satellite = false
    var flat = false
    /// How close the driver likes the map while it follows the car. Kept between drives.
    @AppStorage("mapZoom") private var zoom = 1.0
    @State private var camera: MapCameraPosition = .automatic
    @State private var shown: MapCamera?
    @State private var aimed = 0.0
    @State private var touches = 0
    @State private var feature: MapFeature?
    @State private var placed = false

    var body: some View {
        let nav = app.nav
        Map(position: $camera, selection: $feature) {
            otherRoutes
            chosenRoute
            cameras
            places
            if !steady, let l = app.location.location { Annotation("", coordinate: l.coordinate) { CarPuck().scaleEffect(0.8) } }
        }
        .mapStyle(style)
        .mapFeatureSelectionDisabled { $0.kind != .pointOfInterest }
        .mapControls {}
        .safeAreaPadding(insets)
        .overlay {
            // While following, the camera moves and the arrow stays put, which keeps it smooth.
            if steady { CarPuck().rotationEffect(.degrees(flat ? heading : 0)).padding(insets).allowsHitTesting(false) }
        }
        .onMapCameraChange(frequency: .onEnd) { moved($0.camera) }
        .onChange(of: app.location.location) { track() }
        .onChange(of: nav.moves) { if nav.coasting { track() } }
        .onChange(of: following) { if following { track(quick: true) } }
        .onChange(of: flat) { track(quick: true) }
        .onChange(of: calm) { track(quick: true) }
        .onChange(of: zoomSteps) { a, b in step(closer: b > a) }
        .onChange(of: nav.phase) { _, p in phaseChanged(p) }
        .onChange(of: nav.routes) { if nav.phase == .choosing { showRoute() } }
        .onChange(of: feature) { _, f in
            guard let f else { return }
            Task { if let m = try? await MKMapItemRequest(feature: f).mapItem { await nav.choose(Navigator.place(m), item: m) }; feature = nil }
        }
        .task(id: touches) {
            // After a look around, the map finds its own way back to the car.
            guard touches > 0 else { return }
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled, !following, nav.isDriving || (nav.phase == .idle && app.isMoving) { following = true }
        }
        .onAppear { if nav.phase == .choosing { showRoute() } else if nav.phase == .results { phaseChanged(.results) } else { track(quick: true) } }
    }

    private var style: MapStyle {
        let driving = app.nav.isDriving
        if calm { return .standard(elevation: .flat, pointsOfInterest: driving ? .including([.gasStation, .parking, .hospital, .police]) : .all, showsTraffic: false) }
        if satellite { return .hybrid(elevation: driving ? .flat : .realistic, showsTraffic: true) }
        return .standard(elevation: driving ? .flat : .realistic, pointsOfInterest: driving ? .including([.gasStation, .parking, .hospital, .police]) : .all, showsTraffic: true)
    }

    // MARK: What's on it

    @MapContentBuilder private var otherRoutes: some MapContent {
        let nav = app.nav
        if nav.phase == .choosing {
            ForEach(Array(nav.routes.enumerated()), id: \.offset) { i, r in
                if i != nav.selected { MapPolyline(r.polyline).stroke(Color(hex: 0x8FB0F5), style: .init(lineWidth: 7, lineCap: .round, lineJoin: .round)) }
            }
        }
    }
    @MapContentBuilder private var chosenRoute: some MapContent {
        let nav = app.nav
        if let r = nav.route {
            MapPolyline(r.polyline).stroke(.white.opacity(0.9), style: .init(lineWidth: nav.isDriving ? 15 : 11, lineCap: .round, lineJoin: .round)).mapOverlayLevel(level: .aboveLabels)
            MapPolyline(r.polyline).stroke(c.route, style: .init(lineWidth: nav.isDriving ? 11 : 7, lineCap: .round, lineJoin: .round)).mapOverlayLevel(level: .aboveLabels)
        }
        if nav.isDriving {
            if nav.passed.count > 1 { MapPolyline(coordinates: nav.passed).stroke(Color(hex: 0x9AA3AF), style: .init(lineWidth: 11, lineCap: .round, lineJoin: .round)).mapOverlayLevel(level: .aboveLabels) }
            if nav.toTurn < 600, nav.arrow.count > 1 {
                MapPolyline(coordinates: nav.arrow).stroke(.white, style: .init(lineWidth: 11, lineCap: .round, lineJoin: .round)).mapOverlayLevel(level: .aboveLabels)
                MapPolyline(coordinates: nav.arrowHead).stroke(.white, style: .init(lineWidth: 11, lineCap: .round, lineJoin: .round)).mapOverlayLevel(level: .aboveLabels)
            }
        }
        if nav.phase == .choosing, nav.labels.count == nav.routes.count, nav.labels.indices.contains(nav.selected) {
            // The chosen one last, so it's on top.
            ForEach(Array(nav.routes.enumerated()).sorted { $1.offset == nav.selected && $0.offset != nav.selected }, id: \.offset) { i, r in
                if i == nav.selected || RouteTracker.metres(nav.labels[i], nav.labels[nav.selected]) > r.distance * 0.1 { Annotation("", coordinate: nav.labels[i]) { timeLabel(i, r.expectedTravelTime) } }
            }
        }
    }
    @MapContentBuilder private var cameras: some MapContent {
        if app.settings.roadAlerts, !calm, app.nav.phase != .choosing, (shown?.distance ?? 0) < 12_000 {
            ForEach(Array(app.road.nearby.enumerated()), id: \.offset) { _, x in
                Annotation("", coordinate: x.coordinate) {
                    Image(systemName: x.red ? "light.beacon.max.fill" : "camera.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.black).frame(width: 24, height: 24)
                        .background(Color(hex: 0xFFB020), in: .circle).overlay { Circle().strokeBorder(.white, lineWidth: 1.5) }.accessibilityLabel(x.name)
                }
            }
        }
    }
    @MapContentBuilder private var places: some MapContent {
        let nav = app.nav
        if let d = nav.destination { Marker(d.name, systemImage: "flag.fill", coordinate: d.coordinate).tint(c.bad) }
        if nav.phase == .results { ForEach(Array(nav.results.enumerated()), id: \.offset) { i, m in Marker(m.name ?? "", monogram: Text("\(i + 1)"), coordinate: m.placemark.coordinate).tint(c.fill) } }
        if let p = nav.parked, !nav.isDriving, (nav.distance(to: p) ?? 0) > 40 { Marker("Kluger", systemImage: "car.fill", coordinate: p.coordinate).tint(Color(hex: 0x2B2E33)) }
    }
    private func timeLabel(_ i: Int, _ t: TimeInterval) -> some View {
        let on = i == app.nav.selected
        return Button { app.nav.select(i) } label: {
            Text(Navigator.short(t)).font(.system(size: 15, weight: .semibold)).foregroundStyle(on ? .white : Color(hex: 0x171A20)).padding(.horizontal, 11).frame(height: 32)
                .background(on ? c.fill : .white, in: .capsule).shadow(color: .black.opacity(0.3), radius: 4, y: 2)
        }.buttonStyle(Press())
    }

    // MARK: Moving it

    private var heading: Double { (following ? app.nav.snappedBearing : nil) ?? app.location.course }
    /// The arrow is pinned in place only while the map really is moving with the car.
    private var steady: Bool { following && !camera.positionedByUser && app.location.location != nil }

    private func distance(_ l: CLLocation) -> Double {
        let nav = app.nav, v = max(0, l.speed)
        guard nav.isDriving else { return 1500 + v * 30 }
        // Closer in as a turn comes up, but never so close that the turn itself is out of view.
        return min(560 + v * 36, max(420, nav.toTurn * (tall ? 6 : 4)))
    }
    /// Off the route the same head start applies: where the car will be once the map has caught up.
    private func drawn(_ l: CLLocation) -> CLLocationCoordinate2D {
        app.nav.isDriving && l.speed > 2 && l.course >= 0 && -l.timestamp.timeIntervalSinceNow < 3 ? RouteTracker.offset(l.coordinate, metres: l.speed, bearing: l.course) : l.coordinate
    }
    private func track(quick: Bool = false) {
        guard following, let l = app.location.location else { return }
        // Fingers are on the map: moving it now would pull it out from under them.
        if camera.positionedByUser, !quick { return }
        let nav = app.nav
        aimed = distance(l) * zoom
        // Straight down while driving: tilted, tall buildings hide the route just after a turn.
        let cam = MapCamera(centerCoordinate: nav.snapped ?? drawn(l), distance: aimed, heading: flat ? 0 : heading, pitch: flat || calm || nav.isDriving ? 0 : 42)
        if !placed { placed = true; camera = .camera(cam) }
        else if quick { withAnimation(.easeInOut(duration: 0.5)) { camera = .camera(cam) } }
        // On a hot phone the map moves in short steps, so it can rest in between.
        else { withAnimation(calm ? .easeInOut(duration: 0.3) : .linear(duration: 1.05)) { camera = .camera(cam) } }
    }
    /// A pinch changes how close the map follows. A drag stops it following, to look around.
    private func moved(_ cam: MapCamera) {
        shown = cam
        guard camera.positionedByUser else { return }
        if following, let l = app.location.location, aimed > 0, abs(cam.distance / aimed - 1) > 0.15 {
            zoom = max(0.35, min(12, cam.distance / distance(l)))
            track(quick: true)
        } else { following = false; touches += 1 }
    }
    private func step(closer: Bool) {
        let k = closer ? 0.62 : 1 / 0.62
        if following { zoom = max(0.35, min(12, zoom * k)); track(quick: true); return }
        guard let s = shown else { return }
        touches += 1
        withAnimation(.easeInOut(duration: 0.3)) { camera = .camera(MapCamera(centerCoordinate: s.centerCoordinate, distance: s.distance * k, heading: s.heading, pitch: s.pitch)) }
    }
    private func phaseChanged(_ p: Navigator.Phase) {
        switch p {
        case .driving, .idle: if following { track(quick: true) } else { following = true }
        case .results: following = false; showResults()
        case .choosing: following = false
        case .arrived: break
        }
    }
    /// The closest few and the car. One result far away shouldn't shrink the rest to a dot.
    private func showResults() {
        let near = app.nav.results.prefix(8).map(\.placemark.coordinate) + [app.location.location?.coordinate].compactMap { $0 }
        guard let first = near.first.map(MKMapPoint.init) else { return }
        let r = near.dropFirst().reduce(MKMapRect(origin: first, size: .init(width: 1, height: 1))) { $0.union(MKMapRect(origin: MKMapPoint($1), size: .init(width: 1, height: 1))) }
        withAnimation(.easeInOut(duration: 0.7)) { camera = .rect(r.insetBy(dx: -r.width * 0.15 - 2000, dy: -r.height * 0.15 - 2000)) }
    }
    private func showRoute() {
        // Every option in view, so they can be compared.
        guard let first = app.nav.routes.first?.polyline.boundingMapRect else { return }
        let r = app.nav.routes.dropFirst().reduce(first) { $0.union($1.polyline.boundingMapRect) }
        following = false
        withAnimation(.easeInOut(duration: 0.8)) { camera = .rect(r.insetBy(dx: -r.width * 0.08, dy: -r.height * 0.08)) }
    }
}

struct MapsView: View {
    var body: some View { MapPane() }
}

/// The map with everything needed to use it: search, routes, directions and zoom.
struct MapPane: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    /// On the dashboard the search folds away, so the map stays clear.
    var home = false
    var typingChanged: (Bool) -> Void = { _ in }
    @State private var following = true
    @State private var finding = false
    @State private var zoomSteps = 0
    @AppStorage("mapSatellite") private var satellite = false
    @AppStorage("mapFlat") private var flat = false
    @FocusState private var typing: Bool

    private var searching: Bool { finding || [.results, .choosing].contains(app.nav.phase) || (!home && app.nav.phase == .idle) }

    var body: some View {
        let nav = app.nav
        GeometryReader { g in
            let side = home ? min(300, g.size.width * 0.62) : min(330, g.size.width * 0.44)
            ZStack(alignment: .topLeading) {
                DriveMap(insets: insets(g.size, side), following: $following, zoomSteps: zoomSteps, satellite: satellite, flat: flat)
                    .ignoresSafeArea(edges: home ? [] : tall ? .top : [.top, .bottom, .trailing])
                if searching {
                    VStack(spacing: 0) {
                        if tall { Spacer(minLength: 0) }
                        panel.frame(maxWidth: tall ? .infinity : side, maxHeight: tall ? g.size.height * (typing ? 0.95 : home ? 0.6 : 0.44) : .infinity, alignment: .top).panel(18).padding(home ? 8 : 10)
                    }
                } else if nav.isDriving || nav.phase == .arrived { driving(side) } else { idle(side) }
                if !home, !tall, !typing { speedBox.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(10) }
                if !(tall && typing) {
                    controls.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.trailing, home ? 8 : 12).padding(.top, controlsTop)
                }
            }
        }
        .onChange(of: nav.phase) { typing = false; finding = false }
        .onChange(of: typing) { typingChanged(typing) }
        .onDisappear { typingChanged(false) }
    }

    /// Room kept clear for the cards, so the car is never underneath one.
    private func insets(_ s: CGSize, _ side: CGFloat) -> EdgeInsets {
        let driving = app.nav.isDriving && !searching
        if tall {
            if driving { return EdgeInsets(top: home ? 205 : 300, leading: 0, bottom: 86, trailing: 0) }
            return EdgeInsets(top: 0, leading: 0, bottom: searching ? s.height * (home ? 0.6 : 0.42) : home ? 58 : 0, trailing: searching ? 66 : 0)
        }
        // Sideways, the cards take the left and the road ahead keeps the rest, top to bottom.
        if home { return EdgeInsets(top: driving ? 110 : 0, leading: driving || searching ? side + 10 : 0, bottom: driving || searching ? 0 : 58, trailing: driving ? 112 : searching ? 62 : 0) }
        return EdgeInsets(top: driving ? 120 : 0, leading: side + 14, bottom: 0, trailing: searching ? 66 : 0)
    }
    private var controlsTop: CGFloat {
        guard tall, !searching, app.nav.isDriving || app.nav.phase == .arrived || home else { return home ? 8 : 12 }
        return home ? (app.nav.isDriving ? 134 : 116) : 150
    }

    private var controls: some View {
        VStack(spacing: 0) {
            mapButton(following ? "location.fill" : "location", "Centre on the car", following) { following = true }
            mapButton("plus", "Zoom in") { zoomSteps += 1 }
            mapButton("minus", "Zoom out") { zoomSteps -= 1 }
            if app.nav.isDriving, !searching { mapButton("magnifyingglass", "Add a stop") { finding = true } }
            Menu {
                Toggle("Satellite", systemImage: "globe.asia.australia", isOn: $satellite)
                Toggle("Keep north up", systemImage: "location.north.line", isOn: $flat)
                Toggle("Spoken directions", systemImage: "speaker.wave.2", isOn: Binding { app.settings.voiceGuidance } set: { app.settings.voiceGuidance = $0; if !$0 { app.speaker.stop() } })
                if let d = app.nav.destination { Button("Open in Apple Maps", systemImage: "arrow.up.forward.app") { app.nav.openInAppleMaps(d) }; Button("Open in Google Maps", systemImage: "arrow.up.forward.app") { app.nav.openInGoogleMaps(d) } }
            } label: { mapSymbol("ellipsis") }.accessibilityLabel("Map options")
        }.panel(16).shadow(color: .black.opacity(0.2), radius: 8, y: 3)
    }
    private func mapSymbol(_ s: String, _ on: Bool = false) -> some View {
        Image(systemName: s).font(.system(size: 19, weight: .medium)).foregroundStyle(on ? c.accent : c.ink).frame(width: 50, height: 48).contentShape(.rect)
    }
    private func mapButton(_ s: String, _ label: String, _ on: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { mapSymbol(s, on) }.buttonStyle(Press()).accessibilityLabel(label)
    }

    // MARK: The dashboard's map, before a trip

    private func idle(_ side: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Button { if app.typingLocked { app.voice.toggle() } else { finding = true; typing = true } } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(c.dim)
                        Text(app.typingLocked ? "Say where to" : "Where to?").foregroundStyle(c.ink)
                        Spacer(minLength: 0)
                        if app.nav.busy { ProgressView() }
                    }.padding(.leading, 15).frame(maxHeight: .infinity)
                }.buttonStyle(Press())
                Button { app.voice.toggle() } label: { Image(systemName: "mic").foregroundStyle(c.ink).frame(width: 50, height: 50) }.buttonStyle(Press()).accessibilityLabel("Search by voice")
            }.font(.system(size: 18)).frame(height: 50).frame(maxWidth: tall ? .infinity : side).panel(14).shadow(color: .black.opacity(0.2), radius: 8, y: 3)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    chip("house", app.homeTime.map { "Home · \(Navigator.short($0))" } ?? "Home") {
                        if let h = app.settings.home { Task { await app.go(to: h) } } else {
                            finding = true
                            app.obd.alert = CarAlert(title: "Where's home?", detail: "Search for your address, then tap Set as home.", symbol: "house", critical: false)
                        }
                    }
                    if let w = app.settings.work { chip("briefcase", "Work") { Task { await app.go(to: w) } } }
                    chip("fuelpump", "Petrol") { app.petrol() }
                    chip("parkingsign", "Parking") { Task { await app.nearby("parking", "Parking") } }
                    chip("cup.and.saucer", "Coffee") { Task { await app.nearby("coffee", "Coffee") } }
                    chip("fork.knife", "Food") { Task { await app.nearby("restaurant", "Food") } }
                }.padding(.vertical, 6).padding(.horizontal, 2)
            }.padding(.vertical, -6).padding(.trailing, tall ? 0 : 62)
            CameraChip()
            Spacer(minLength: 0)
            SuggestionChip()
        }.padding(8)
    }
    private func chip(_ s: String, _ t: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 7) { Image(systemName: s).font(.system(size: 15)); Text(t).lineLimit(1) }
                .font(.system(size: 15, weight: .medium)).foregroundStyle(c.ink).padding(.horizontal, 14).frame(height: 44).background(c.panel, in: .capsule).shadow(color: .black.opacity(0.18), radius: 5, y: 2)
        }.buttonStyle(Press())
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
                if finding { Button { typing = false; finding = false; nav.query = "" } label: { Image(systemName: "chevron.down").font(.system(size: 16, weight: .medium)).foregroundStyle(c.dim).frame(width: 38, height: 44) }.accessibilityLabel("Close search") }
            }.font(.system(size: 18)).padding(.leading, 13).padding(.trailing, 6).background(c.raised, in: .rect(cornerRadius: 12, style: .continuous)).padding(10)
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
                        PlaceRow(symbol: "parkingsign.circle", title: "Save parking spot", detail: "Remember where the car is now") { Task { await app.saveParking() } }
                    }
                }.padding(.bottom, 8)
            }.scrollDismissesKeyboard(.immediately)
        }
    }
    private func quick(_ s: String, _ t: String, _ q: String) -> some View { PillButton(t, s) { Task { await app.nav.search(q, title: t) } } }

    // MARK: Driving

    /// Speed, the limit, and any camera coming up.
    private var speedBox: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if !app.nav.isDriving || finding { CameraChip() }
            if let v = app.speed, app.nav.isDriving || v > 5 || app.obd.isLive {
                HStack(spacing: 10) {
                    if let l = app.road.limit { LimitSign(limit: l, size: 50) }
                    VStack(spacing: -2) { Text("\(Int(v))").font(.dial(30)); Text("km/h").font(.system(size: 12)).foregroundStyle(c.dim) }.foregroundStyle(app.road.isOver(v) ? c.bad : c.ink).frame(minWidth: 52)
                }.padding(.horizontal, 14).frame(height: 70).panel(18)
            }
        }
    }

    private func driving(_ side: CGFloat) -> some View {
        let nav = app.nav
        return ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 8) {
                if nav.phase == .arrived {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("You've arrived", systemImage: "flag.checkered").font(.system(size: 24, weight: .medium))
                        Text(nav.destination?.name ?? "").font(.system(size: 17)).opacity(0.85)
                    }.foregroundStyle(c.ink).padding(18).frame(maxWidth: .infinity, alignment: .leading).panel()
                    if let o = nav.onward {
                        Button { Task { await nav.carryOn() } } label: { ButtonFace(title: "Carry on to \(o.name)", filled: true, wide: true) }.buttonStyle(Press())
                        PillButton("End trip") { nav.cancel() }
                    } else { PillButton("Done", filled: true) { nav.cancel() } }
                } else {
                    TurnCard(small: home).frame(width: tall ? nil : max(225, side * 0.7))   // Narrower than the cards below, to leave the roads in view.
                    CameraChip()   // Under the turn, clear of the trip bar and its close button.
                    if nav.coasting { Label("No GPS here. Following the car's speed.", systemImage: "location.slash").font(.system(size: 14)).foregroundStyle(c.ink).padding(.horizontal, 12).padding(.vertical, 8).panel(12) }
                    if let o = nav.offer { OfferCard(offer: o) }
                }
                Spacer(minLength: 0)
                if nav.isDriving { TripBar() }
            }.frame(maxWidth: tall ? .infinity : side)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }.padding(home ? 8 : 10)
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
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: nav.offRoute ? "arrow.triangle.2.circlepath" : nav.turnAround ? "arrow.uturn.down" : nav.turn?.symbol ?? "arrow.up").font(.system(size: 29, weight: .semibold)).frame(width: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(nav.offRoute ? "New route" : nav.turnAround ? "Turn around" : Maneuver.distance(nav.toTurn)).font(.dial(25, .semibold)).contentTransition(.numericText())
                    Text(nav.offRoute ? (nav.rerouting ? "Finding the best way from here" : "Keep driving while I look for one") : nav.turnAround ? "When it's safe" : nav.turn?.text ?? "Follow the route").font(.system(size: 15.5, weight: .medium)).lineLimit(2).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 11).padding(.vertical, 8)
            if let a = nav.after, !nav.offRoute, !nav.turnAround, !small || nav.toTurn < 400 {
                HStack(spacing: 8) { Text("Then"); Image(systemName: a.symbol).fontWeight(.bold); Text(a.text).lineLimit(1).minimumScaleFactor(0.75) }
                    .font(.system(size: 13)).padding(.horizontal, 12).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading).background(.black.opacity(0.18))
            }
        }
        .foregroundStyle(.white).background(Color(hex: 0x2B57D0)).clipShape(.rect(cornerRadius: 14, style: .continuous)).shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
}

/// Another way that's clearly quicker right now. It goes by itself if it's ignored.
struct OfferCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    let offer: Navigator.Offer
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Saves \(Navigator.short(offer.saves))").font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink)
                Text("via \(offer.route.name)\(offer.route.hasTolls ? " · Tolls" : "")").font(.system(size: 14)).foregroundStyle(c.dim)
            }.lineLimit(1)
            Spacer(minLength: 0)
            PillButton("Go", filled: true) { app.nav.takeOffer() }
            Button { app.nav.dropOffer() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(c.dim).frame(width: 40, height: 46) }.buttonStyle(Press()).accessibilityLabel("Stay on this route")
        }.padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 6).panel(16)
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
                        Button { Task { await nav.choose(p, item: m) } } label: {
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
    @State private var details: MKMapItem?
    var body: some View {
        let nav = app.nav
        VStack(spacing: 0) {
            PanelHeader(title: nav.destination?.name ?? "") { nav.close() }
            if nav.busy { HStack(spacing: 10) { ProgressView(); Text("Finding routes").foregroundStyle(c.dim) }.font(.system(size: 16)).padding(24) }
            tolls
            if app.settings.avoidTolls, !nav.routes.isEmpty, nav.routes.allSatisfy(\.hasTolls) {
                Text("Every route there has a toll.").font(.system(size: 14)).foregroundStyle(c.warn).padding(.horizontal, 14).padding(.bottom, 7).frame(maxWidth: .infinity, alignment: .leading)
            }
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
                                PillButton("Apple Maps", "arrow.up.forward.app") { nav.openInAppleMaps(d) }
                                if #available(iOS 18, *), let m = nav.item { PillButton("Details", "info.circle") { details = m } }
                                if let n = nav.item?.phoneNumber { PillButton("Call", "phone") { Phone.call(n) } }
                                if app.settings.saved.contains(d) { PillButton("Saved", "star.fill") { app.settings.saved.removeAll { $0 == d } } } else { PillButton("Save", "star") { app.settings.saved.append(d) } }
                                PillButton("Set as home", "house") { app.settings.home = d }
                                PillButton("Set as work", "briefcase") { app.settings.work = d }
                            }
                        }
                    }
                }.padding(.horizontal, 10)
            }
            if nav.route != nil {
                HStack(spacing: 8) {
                    if nav.paused != nil {
                        // A trip is under way: stop here first, or go here instead.
                        PillButton("Go instead") { nav.start() }
                        Button { nav.start(stop: true) } label: { ButtonFace(title: "Add stop", filled: true, wide: true) }.buttonStyle(Press())
                    } else {
                        square("play.fill", "Preview the drive") { nav.start(preview: true) }
                        if let d = nav.destination { PillButton("Google") { nav.openInGoogleMaps(d) }.accessibilityLabel("Open in Google Maps") }
                        Button { nav.start() } label: { ButtonFace(title: "Start", filled: true, wide: true) }.buttonStyle(Press())
                    }
                }.padding(10)
            }
        }.modifier(PlaceDetails(item: $details))
    }
    private func square(_ s: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: s).font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink).frame(width: 50, height: 46).background(c.raised, in: .rect(cornerRadius: 10, style: .continuous)) }.buttonStyle(Press()).accessibilityLabel(label)
    }

    /// Finds the routes again straight away, so the difference in time is easy to see.
    private var tolls: some View {
        let on = app.settings.avoidTolls
        return Button {
            app.settings.avoidTolls.toggle()
            if let d = app.nav.destination { Task { await app.nav.choose(d, item: app.nav.item) } }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "dollarsign.circle").font(.system(size: 19, weight: .light))
                Text("Avoid tolls").font(.system(size: 16, weight: .medium))
                Spacer()
                Capsule().fill(on ? c.fill : c.dim.opacity(0.45)).frame(width: 46, height: 28).overlay(alignment: on ? .trailing : .leading) { Circle().fill(.white).padding(3) }
            }.foregroundStyle(c.ink).padding(.horizontal, 13).frame(height: 46).background(c.raised, in: .rect(cornerRadius: 12, style: .continuous))
        }.buttonStyle(Press()).accessibilityLabel("Avoid tolls").accessibilityValue(on ? "On" : "Off").padding(.horizontal, 10).padding(.bottom, 7)
    }
    private func fuel(_ r: MKRoute) -> String {
        let l = r.distance / 100_000 * app.settings.economy
        return String(format: "About %.1f L of petrol", l)
    }
}

/// Apple's own page about a place: photos, hours, reviews and phone number.
private struct PlaceDetails: ViewModifier {
    @Binding var item: MKMapItem?
    func body(content: Content) -> some View {
        if #available(iOS 18, *) { content.mapItemDetailSheet(item: $item) } else { content }
    }
}
