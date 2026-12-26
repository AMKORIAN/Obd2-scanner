import SwiftUI

/// The car on one side, the map on the other, music underneath.
struct DashboardView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    @State private var following = true

    var body: some View {
        GeometryReader { g in
            if tall {
                VStack(spacing: 10) { CarPane().frame(height: min(390, g.size.height * 0.56)); map; NowPlayingBar() }
            } else {
                HStack(spacing: 12) {
                    CarPane().frame(width: g.size.width * 0.41)
                    VStack(spacing: 10) { map; NowPlayingBar() }
                }
            }
        }.padding(10)
    }

    private var map: some View {
        ZStack(alignment: .topLeading) {
            DriveMap(insets: app.nav.isDriving ? EdgeInsets(top: 74, leading: 0, bottom: 20, trailing: 0) : EdgeInsets(), compact: true, following: $following)
                .allowsHitTesting(false)
            Color.clear.contentShape(.rect).onTapGesture { app.open(.maps) }.accessibilityLabel("Open Maps").accessibilityAddTraits(.isButton)
            if app.nav.isDriving {
                VStack(alignment: .leading) {
                    TurnCard(small: true)
                    Spacer()
                    Text("\(clockText(app.nav.arrival)) · \(Navigator.short(app.nav.remainingTime))").font(.system(size: 15, weight: .medium)).foregroundStyle(c.ink).padding(.horizontal, 13).frame(height: 34).panel(10).frame(maxWidth: .infinity, alignment: .trailing)
                }.padding(8).allowsHitTesting(false)
            } else { SuggestionChip().padding(8) }
        }
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .onChange(of: app.nav.phase) { following = true }
        .onAppear { following = true }
    }
}

/// Speed, the car, how it's doing, and the four things you do most.
struct CarPane: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    var body: some View {
        let o = app.obd, moving = o.isLive || (app.speed ?? 0) > 5, bad = o.faults.stored.count + o.faults.pending.count
        VStack(spacing: tall ? 12 : 6) {
            header(moving)
            Button { app.openCar(.gauges) } label: { CarStage(paint: app.settings.paint, speed: app.speed ?? 0, lights: c.night && (o.engineRunning || app.nav.isDriving)) }.buttonStyle(Press())
            figures
            controls(bad)
        }.padding(.vertical, 4)
    }
    private func header(_ moving: Bool) -> some View {
        let o = app.obd
        return HStack(alignment: .top) {
                if moving {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(app.speed.map { "\(Int($0))" } ?? "–").font(.dial(tall ? 72 : 62, .light)).foregroundStyle((app.speed ?? 0) > app.settings.speedLimit ? c.bad : c.ink).contentTransition(.numericText())
                        Text("km/h").font(.system(size: 15)).foregroundStyle(c.dim)
                    }.frame(height: tall ? 66 : 56)
                } else {
                    Text("Kluger").font(.system(size: 30, weight: .medium)).foregroundStyle(c.ink)
                }
                Spacer(minLength: 6)
                HStack(spacing: 6) {
                    Circle().fill(o.isLive ? c.good : c.dim).frame(width: 7, height: 7)
                    Text(o.isLive ? (o.isDemo ? "Demo" : "Connected") : o.state == .off ? "Not connected" : "Waiting").font(.system(size: 14)).foregroundStyle(c.dim).lineLimit(1)
                }.padding(.top, moving ? 12 : 10)
            }.padding(.horizontal, 6)
    }
    @ViewBuilder private var figures: some View {
        let o = app.obd
            if o.isLive {
                HStack(spacing: 0) {
                    stat(o.rangeKm.map { "\(Int($0)) km" } ?? "–", "Range", (o.fuelPercent ?? 100) < 14 ? c.bad : nil, .gauges)
                    stat(o.value("coolant").map { "\(Int($0))°" } ?? "–", "Coolant", (o.value("coolant") ?? 0) >= 105 ? c.bad : nil, .gauges)
                    stat(o.health.map { "\($0.score)" } ?? "–", "Health", o.health.map { c.score($0.score) }, .health)
                }
            } else if o.state == .off {
                PillButton("Connect the car", filled: true) { app.openCar(.gauges); o.connect() }
            } else {
                Text(o.statusText).font(.system(size: 14)).foregroundStyle(c.dim).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
            }
    }
    private func controls(_ bad: Int) -> some View {
        let o = app.obd
        return HStack(spacing: 0) {
                quick("house", "Home") {
                    if let h = app.settings.home { Task { await app.go(to: h) } } else {
                        app.open(.maps); app.obd.alert = CarAlert(title: "Where's home?", detail: "Search for your address, then tap Set as home.", symbol: "house", critical: false)
                    }
                }
                quick("fuelpump", "Petrol") { Task { await app.nearby("petrol station", "Petrol") } }
                quick("parkingsign", "Parking") { Task { await app.nearby("parking", "Parking") } }
                quick("engine.combustion", "Codes", badge: o.isLive && bad > 0 ? c.bad : nil) { app.openCar(.codes) }
            }
    }
    private func stat(_ v: String, _ l: String, _ tint: Color?, _ tab: CarTab) -> some View {
        Button { app.openCar(tab) } label: {
            VStack(spacing: 0) { Text(v).font(.dial(20)).foregroundStyle(tint ?? c.ink).lineLimit(1).minimumScaleFactor(0.7); Text(l).font(.system(size: 13)).foregroundStyle(c.dim) }.frame(maxWidth: .infinity)
        }.buttonStyle(Press())
    }
    private func quick(_ s: String, _ l: String, badge: Color? = nil, _ run: @escaping () -> Void) -> some View {
        RoundButton(symbol: s, label: l, badge: badge, caption: tall, action: run).frame(maxWidth: .infinity)
    }
}

struct Artwork: View {
    @Environment(AppModel.self) private var app
    let size: CGFloat
    var body: some View {
        ZStack {
            if let i = app.music.artwork { Image(uiImage: i).resizable().scaledToFill() } else {
                LinearGradient(colors: [Color(hex: 0x4A4F57), Color(hex: 0x17191C)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: size * 0.38, weight: .thin)).foregroundStyle(.white.opacity(0.9))
            }
        }.frame(width: size, height: size).clipShape(.rect(cornerRadius: max(8, size * 0.06), style: .continuous))
    }
}

struct Transport: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var large = false
    var body: some View {
        HStack(spacing: large ? 22 : 6) {
            b("backward.fill", "Previous", large ? 25 : 17) { app.music.previous() }
            b(app.music.playing ? "pause.fill" : "play.fill", app.music.playing ? "Pause" : "Play", large ? 42 : 24) { app.music.toggle() }
            b("forward.fill", "Next", large ? 25 : 17) { app.music.next() }
        }
    }
    private func b(_ s: String, _ l: String, _ z: CGFloat, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: s).font(.system(size: z, weight: .regular)).foregroundStyle(c.ink).frame(width: large ? 76 : 46, height: large ? 60 : 48) }.buttonStyle(Press()).accessibilityLabel(l)
    }
}

struct NowPlayingBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        let m = app.music
        HStack(spacing: 4) {
            Button { app.open(.music) } label: {
                HStack(spacing: 12) {
                    Artwork(size: 46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(m.title ?? "Nothing playing").font(.system(size: 16, weight: .medium)).foregroundStyle(c.ink)
                        Text(m.title == nil ? (m.allowed ? "Choose music" : "Set up music") : m.artist).font(.system(size: 14)).foregroundStyle(c.dim)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }.frame(maxHeight: .infinity)
            }.buttonStyle(Press())
            if m.title != nil || m.allowed { Transport() }
        }.padding(.leading, 10).padding(.trailing, 6).frame(height: 66).panel()
    }
}

/// One useful thing to do next, chosen from what the app knows.
struct SuggestionChip: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        let s = suggestion
        Button(action: s.run) {
            HStack(spacing: 10) {
                Image(systemName: s.symbol).font(.system(size: 18, weight: .light)).foregroundStyle(c.ink).frame(width: 24)
                VStack(alignment: .leading, spacing: 0) {
                    Text(s.title).font(.system(size: 15, weight: .medium)).foregroundStyle(c.ink)
                    Text(s.detail).font(.system(size: 13)).foregroundStyle(c.dim)
                }.lineLimit(1)
            }.padding(.horizontal, 13).frame(height: 48).panel(12)
        }.buttonStyle(Press())
    }
    private var suggestion: (symbol: String, title: String, detail: String, run: () -> Void) {
        if let f = app.obd.fuelPercent, f < 14, !app.nav.isDriving { return ("fuelpump", "Find petrol", app.obd.rangeKm.map { "About \(Int($0)) km left in the tank" } ?? "Fuel is low", { Task { await app.nearby("petrol station", "Petrol") } }) }
        if let e = app.calendar.next, e.start.timeIntervalSinceNow < 7200 {
            return ("calendar", e.title, "\(e.start.formatted(date: .omitted, time: .shortened))\(e.location.map { " · \($0)" } ?? "")", { app.open(.calendar) })
        }
        if let r = app.weather.forecast?.headsUp { return ("umbrella", r, "Headlights on, longer gap to the car ahead", { app.open(.weather) }) }
        if !app.nav.isDriving, let h = app.settings.home, let t = app.homeTime { return ("house", "Home in \(Navigator.short(t))", "With traffic right now", { Task { await app.go(to: h) } }) }
        if let w = app.weather.forecast { return (Forecast.symbol(w.code, day: w.isDay), "\(Int(w.temp.rounded()))° \(Forecast.text(w.code).lowercased())", "in \(w.place)", { app.open(.weather) }) }
        return ("magnifyingglass", "Where to?", "Search Apple Maps", { app.open(.maps) })
    }
}

/// Big mirrored figures that reflect off the windscreen at night.
struct HeadUpView: View {
    @Environment(AppModel.self) private var app
    @State private var mirrored = true
    @State private var showControls = true
    @State private var before: CGFloat = 0.5
    @Environment(\.scenePhase) private var phase
    var body: some View {
        let over = (app.speed ?? 0) > app.settings.speedLimit, col = Color(hex: over ? 0xFF4B2E : 0x7CFFB2)
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { g in
                HStack(spacing: 30) {
                    VStack(spacing: -4) {
                        Text(app.speed.map { "\(Int($0))" } ?? "–").font(.dial(min(g.size.height * 0.62, g.size.width * 0.27), .bold)).lineLimit(1).minimumScaleFactor(0.5)
                        Text("km/h").font(.system(size: 24, weight: .medium)).opacity(0.75)
                    }.frame(maxWidth: .infinity)
                    if app.nav.isDriving, let t = app.nav.turn {
                        VStack(spacing: 8) {
                            Image(systemName: t.symbol).font(.system(size: 92, weight: .bold))
                            Text(Maneuver.distance(app.nav.toTurn)).font(.dial(42, .bold))
                            Text(t.text).font(.system(size: 19, weight: .medium)).multilineTextAlignment(.center).lineLimit(2).opacity(0.8)
                        }.frame(maxWidth: .infinity)
                    } else if let r = app.obd.value("rpm") {
                        VStack(alignment: .leading, spacing: 16) {
                            bar("rpm", "\(Int(r / 50) * 50)", r / 7000); bar("coolant", app.obd.value("coolant").map { "\(Int($0))°" } ?? "–", ((app.obd.value("coolant") ?? 30) - 30) / 90)
                            if let k = app.obd.rangeKm { bar("range", "\(Int(k)) km", (app.obd.fuelPercent ?? 0) / 100) }
                        }.frame(maxWidth: .infinity)
                    }
                }.foregroundStyle(col).frame(maxHeight: .infinity)
            }.padding(20).scaleEffect(x: 1, y: mirrored ? -1 : 1).animation(.spring(duration: 0.5), value: mirrored)
            if showControls {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        PillButton(mirrored ? "Read directly" : "Mirror for windscreen", "arrow.up.and.down.righttriangle.up.righttriangle.down") { mirrored.toggle() }
                        PillButton("Close", "xmark") { app.open(.dashboard) }
                    }
                    Text(mirrored ? "Lay the phone flat on the dash at night. Tap the screen to hide this." : "Tap the screen to hide this.").font(.system(size: 14)).foregroundStyle(.white.opacity(0.7))
                }.padding(18).environment(\.palette, Palette(night: true)).transition(.opacity)
            }
        }
        .contentShape(.rect).onTapGesture { withAnimation { showControls.toggle() } }
        .onAppear { before = UIScreen.main.brightness; UIScreen.main.brightness = 1 }
        .onDisappear { UIScreen.main.brightness = before }
        // Leaving for another app must not keep the phone at full brightness.
        .onChange(of: phase) { _, p in if p == .background || p == .inactive { UIScreen.main.brightness = before } else { UIScreen.main.brightness = 1 } }
    }
    private func bar(_ l: String, _ v: String, _ f: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(l).opacity(0.75); Spacer(); Text(v).font(.dial(24, .bold)) }.font(.system(size: 19, weight: .medium))
            GeometryReader { g in Capsule().opacity(0.18); Capsule().frame(width: max(6, g.size.width * max(0, min(1, f)))) }.frame(height: 9).animation(.easeOut(duration: 0.3), value: f)
        }
    }
}
