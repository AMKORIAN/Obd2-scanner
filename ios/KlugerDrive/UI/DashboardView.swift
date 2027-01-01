import SwiftUI

/// The map takes most of the page. The car's readings and the music sit in a slim strip beside it.
struct DashboardView: View {
    @Environment(\.tall) private var tall
    @State private var typing = false

    var body: some View {
        GeometryReader { g in
            let layout = tall ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                // The keyboard needs the room while a place is being typed.
                if !typing { CarStrip().frame(width: tall ? nil : max(188, g.size.width * 0.27), height: tall ? 116 : nil) }
                MapPane(home: true, typingChanged: { typing = $0 }).clipShape(.rect(cornerRadius: 18, style: .continuous))
                if tall, !typing { NowPlayingBar() }
            }
        }.padding(8)
    }
}

/// What the car is doing, at a glance.
struct CarStrip: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall

    var body: some View {
        if tall {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    if moving { HStack(spacing: 6) { speed; if let l = app.road.limit { LimitSign(limit: l, size: 42) } } } else { car }
                    status
                }.frame(width: 138, alignment: .leading).frame(maxHeight: .infinity)
                readings
            }.padding(.leading, 4)
        } else {
            VStack(spacing: 8) {
                HStack(alignment: .center) {
                    if moving { speed } else { Text("Kluger").font(.system(size: 26, weight: .medium)).foregroundStyle(c.ink) }
                    Spacer(minLength: 4)
                    if moving, let l = app.road.limit { LimitSign(limit: l, size: 46).padding(.trailing, 4) }
                    if app.obd.isLive { dot } else { status }
                }.frame(height: 54).padding(.horizontal, 4)
                car.frame(maxHeight: .infinity)
                readings
                MiniPlayer()
            }
        }
    }

    private var moving: Bool { app.obd.isLive || (app.speed ?? 0) > 5 }

    private var speed: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(app.speed.map { "\(Int($0))" } ?? "–").font(.dial(60, .light)).foregroundStyle(app.road.isOver(app.speed) ? c.bad : c.ink)
            Text("km/h").font(.system(size: 14)).foregroundStyle(c.dim)
        }.lineLimit(1).minimumScaleFactor(0.7).accessibilityElement(children: .combine)
    }
    private var car: some View {
        Button { app.openCar(.gauges) } label: {
            CarStage(paint: app.settings.paint, speed: app.speed ?? 0, lights: c.night && (app.obd.engineRunning || app.nav.isDriving))
        }.buttonStyle(Press())
    }
    private var dot: some View { Circle().fill(app.obd.isLive ? c.good : c.dim).frame(width: 8, height: 8).accessibilityLabel(app.obd.isLive ? "Car connected" : "Car not connected") }
    private var status: some View {
        HStack(spacing: 6) {
            dot
            Text(app.obd.isLive ? (app.obd.isDemo ? "Demo" : "Connected") : app.obd.state == .off ? "Not connected" : "Waiting").font(.system(size: 13)).foregroundStyle(c.dim).lineLimit(1)
        }
    }

    @ViewBuilder private var readings: some View {
        let o = app.obd
        if o.isLive {
            let hot = (o.value("coolant") ?? 0) >= 105, bad = o.faults.stored.count + o.faults.pending.count
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    reading(o.rangeKm.map { "\(Int($0)) km" }, "Range", (o.fuelPercent ?? 100) < 14 ? c.bad : nil, .gauges)
                    reading(o.value("coolant").map { "\(Int($0))°" }, "Coolant", hot ? c.bad : nil, .gauges)
                }
                HStack(spacing: 6) {
                    reading(o.volts.map { String(format: "%.1f V", $0) }, "Battery", o.engineRunning && (o.volts ?? 14) < 12.8 ? c.warn : nil, .health)
                    if bad > 0 { reading("\(bad)", bad == 1 ? "Code" : "Codes", c.bad, .codes) }
                    else { reading(o.health.map { "\($0.score)" }, "Health", o.health.map { c.score($0.score) }, .health) }
                }
            }
        } else if o.state == .off {
            Button { app.openCar(.gauges); o.connect() } label: { ButtonFace(title: "Connect the car", filled: true, wide: true) }.buttonStyle(Press())
        } else {
            Text(o.statusText).font(.system(size: 14)).foregroundStyle(c.dim).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.85).frame(maxWidth: .infinity)
        }
    }
    private func reading(_ v: String?, _ l: String, _ tint: Color?, _ tab: CarTab) -> some View {
        Button { app.openCar(tab) } label: {
            VStack(spacing: 0) {
                Text(v ?? "–").font(.dial(19)).foregroundStyle(tint ?? c.ink).lineLimit(1).minimumScaleFactor(0.7)
                Text(l).font(.system(size: 13)).foregroundStyle(c.dim)
            }.frame(maxWidth: .infinity).frame(height: tall ? 54 : 48).panel(12)
        }.buttonStyle(Press())
    }
}

/// The music, narrow enough for the strip.
struct MiniPlayer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        let m = app.music
        VStack(spacing: 0) {
            Button { app.open(.music) } label: {
                HStack(spacing: 9) {
                    Artwork(size: 38)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(m.title ?? "Nothing playing").font(.system(size: 15, weight: .medium)).foregroundStyle(c.ink)
                        Text(m.title == nil ? (m.ready ? "Choose music" : "Set up music") : m.artist).font(.system(size: 13)).foregroundStyle(c.dim)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }
            }.buttonStyle(Press())
            if m.title != nil || m.ready { Transport() }
        }.padding(.horizontal, 8).padding(.top, 8).padding(.bottom, m.title != nil || m.ready ? 0 : 8).panel(14)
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
                        Text(m.title == nil ? (m.ready ? "Choose music" : "Set up music") : m.artist).font(.system(size: 14)).foregroundStyle(c.dim)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }.frame(maxHeight: .infinity)
            }.buttonStyle(Press())
            if m.title != nil || m.ready { Transport() }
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
        if let f = app.obd.fuelPercent, f < 14, !app.nav.isDriving { return ("fuelpump", "Find petrol", app.obd.rangeKm.map { "About \(Int($0)) km left in the tank" } ?? "Fuel is low", { app.petrol() }) }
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
        let over = app.road.isOver(app.speed), col = Color(hex: over ? 0xFF4B2E : 0x7CFFB2)
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { g in
                HStack(spacing: 30) {
                    VStack(spacing: -4) {
                        Text(app.speed.map { "\(Int($0))" } ?? "–").font(.dial(min(g.size.height * 0.62, g.size.width * 0.27), .bold)).lineLimit(1).minimumScaleFactor(0.5)
                        Text(app.road.limit.map { "km/h · limit \($0.kmh)" } ?? "km/h").font(.system(size: 24, weight: .medium)).opacity(0.75)
                        if let a = app.road.ahead { Label("Camera \(Maneuver.distance(a.metres))", systemImage: "camera.fill").font(.system(size: 24, weight: .bold)).padding(.top, 10) }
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
