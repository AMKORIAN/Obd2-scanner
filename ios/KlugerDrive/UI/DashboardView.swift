import SwiftUI

/// Map, music and the car on one screen.
struct DashboardView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    @State private var following = true

    var body: some View {
        GeometryReader { g in
            if tall {
                VStack(spacing: 10) { map; NowPlayingCard().frame(height: 150); CarCard().frame(height: 170); SuggestionRow() }
            } else {
                HStack(spacing: 10) {
                    VStack(spacing: 10) { map; SuggestionRow() }.frame(width: g.size.width * 0.54)
                    VStack(spacing: 10) { CarCard(); NowPlayingCard() }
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
                    Text("\(clockText(app.nav.arrival)) · \(Navigator.short(app.nav.remainingTime))").font(.system(size: 15, weight: .semibold)).foregroundStyle(c.ink).padding(.horizontal, 13).frame(height: 34).panel(17).frame(maxWidth: .infinity, alignment: .trailing)
                }.padding(8).allowsHitTesting(false)
            }
        }
        .clipShape(.rect(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(c.line).allowsHitTesting(false) }
        .onChange(of: app.nav.phase) { following = true }
        .onAppear { following = true }
    }
}

struct CarCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        let o = app.obd
        Button { if o.isLive { app.openCar(.gauges) } else if o.hasRememberedAdapter { o.connect() } else { app.openCar(.gauges) } } label: {
            HStack(spacing: 14) {
                Dial(value: app.speed, maximum: 200, major: 40, minor: 2, readout: app.speed.map { "\(Int($0))" } ?? "–", unit: "km/h").aspectRatio(1, contentMode: .fit)
                if o.isLive {
                    VStack(alignment: .leading, spacing: 9) {
                        LevelBar(title: "Coolant", symbol: "thermometer.medium", text: o.value("coolant").map { "\(Int($0))°" } ?? "–", fraction: o.value("coolant").map { ($0 - 30) / 90 }, tint: (o.value("coolant") ?? 0) >= 105 ? c.bad : nil)
                        LevelBar(title: "Range", symbol: "fuelpump.fill", text: o.rangeKm.map { "\(Int($0)) km" } ?? "–", fraction: o.fuelPercent.map { $0 / 100 }, tint: (o.fuelPercent ?? 100) < 14 ? c.bad : nil)
                        HStack(spacing: 6) {
                            let bad = o.faults.stored.count + o.faults.pending.count
                            Image(systemName: bad > 0 ? "engine.combustion.badge.exclamationmark.fill" : "checkmark.seal.fill").foregroundStyle(bad > 0 ? c.bad : c.good)
                            Text(bad > 0 ? "\(bad) code\(bad == 1 ? "" : "s")" : "No codes").foregroundStyle(c.ink)
                            Spacer(minLength: 0)
                            if let h = o.health { Text("\(h.score)").font(.dial(15)).foregroundStyle(c.score(h.score)) }
                        }.font(.system(size: 14, weight: .medium))
                    }
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Kluger").font(.system(size: 18, weight: .semibold)).foregroundStyle(c.ink)
                        Text(o.state == .off ? "Tap to connect your OBD adapter" : o.statusText).font(.system(size: 14)).foregroundStyle(c.dim).multilineTextAlignment(.leading).lineLimit(3).minimumScaleFactor(0.85)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(13).frame(maxWidth: .infinity, maxHeight: .infinity).panel()
        }.buttonStyle(Press())
    }
}

struct Artwork: View {
    @Environment(AppModel.self) private var app
    let size: CGFloat
    var body: some View {
        ZStack {
            if let i = app.music.artwork { Image(uiImage: i).resizable().scaledToFill() } else {
                LinearGradient(colors: [Color(hex: 0xC9583A), Color(hex: 0x5D2338)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(Color(hex: 0xFFC27A)).frame(width: size * 0.36).offset(x: size * 0.14, y: -size * 0.10)
                Rectangle().fill(Color(hex: 0x3A1626)).frame(height: size * 0.36).frame(maxHeight: .infinity, alignment: .bottom)
            }
        }.frame(width: size, height: size).clipShape(.rect(cornerRadius: size * 0.12, style: .continuous))
    }
}

struct Transport: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var large = false
    var body: some View {
        HStack(spacing: large ? 22 : 6) {
            b("backward.fill", "Previous", large ? 26 : 19) { app.music.previous() }
            b(app.music.playing ? "pause.fill" : "play.fill", app.music.playing ? "Pause" : "Play", large ? 38 : 27) { app.music.toggle() }
            b("forward.fill", "Next", large ? 26 : 19) { app.music.next() }
        }
    }
    private func b(_ s: String, _ l: String, _ z: CGFloat, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: s).font(.system(size: z, weight: .semibold)).foregroundStyle(c.ink).frame(width: large ? 70 : 52, height: large ? 60 : 48) }.buttonStyle(Press()).accessibilityLabel(l)
    }
}

struct NowPlayingCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        let m = app.music
        GeometryReader { g in
            VStack(spacing: 4) {
                Button { app.open(.music) } label: {
                    HStack(spacing: 12) {
                        Artwork(size: min(70, g.size.height - 72))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.title ?? "Nothing playing").font(.system(size: 17, weight: .semibold)).foregroundStyle(c.ink)
                            Text(m.title == nil ? (m.allowed ? "Tap to choose music" : "Tap to set up music") : m.artist).font(.system(size: 14)).foregroundStyle(c.dim)
                        }.lineLimit(1)
                        Spacer(minLength: 0)
                    }.frame(maxHeight: .infinity)
                }.buttonStyle(Press())
                Transport().disabled(m.title == nil && !m.allowed).opacity(m.title == nil && !m.allowed ? 0.4 : 1)
            }.padding(.horizontal, 13).padding(.vertical, 8)
        }.panel()
    }
}

/// One useful thing to do next, chosen from what the app knows.
struct SuggestionRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        let s = suggestion
        Button(action: s.run) {
            HStack(spacing: 11) {
                Image(systemName: s.symbol).font(.system(size: 19, weight: .semibold)).foregroundStyle(c.amber).frame(width: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text(s.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(c.ink)
                    Text(s.detail).font(.system(size: 13)).foregroundStyle(c.dim)
                }.lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(c.dim)
            }.padding(.horizontal, 15).frame(height: 56).panel(18)
        }.buttonStyle(Press())
    }
    private var suggestion: (symbol: String, title: String, detail: String, run: () -> Void) {
        if let f = app.obd.fuelPercent, f < 14, !app.nav.isDriving { return ("fuelpump.fill", "Find petrol", app.obd.rangeKm.map { "About \(Int($0)) km left in the tank" } ?? "Fuel is low", { Task { await app.nearby("petrol station", "Petrol") } }) }
        if let e = app.calendar.next, e.start.timeIntervalSinceNow < 7200 {
            return ("calendar", e.title, "\(e.start.formatted(date: .omitted, time: .shortened))\(e.location.map { " · \($0)" } ?? "")", { app.open(.calendar) })
        }
        if let r = app.weather.forecast?.headsUp { return ("umbrella.fill", r, "Headlights on, longer gap to the car ahead", { app.open(.weather) }) }
        if !app.nav.isDriving, let h = app.settings.home, let t = app.homeTime { return ("house.fill", "Home in \(Navigator.short(t))", "With traffic right now", { Task { await app.go(to: h) } }) }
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
    var body: some View {
        let over = (app.speed ?? 0) > app.settings.speedLimit, col = Color(hex: over ? 0xFF4B2E : 0x7CFFB2)
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { g in
                HStack(spacing: 30) {
                    VStack(spacing: -4) {
                        Text(app.speed.map { "\(Int($0))" } ?? "–").font(.dial(min(g.size.height * 0.62, g.size.width * 0.27), .bold)).lineLimit(1).minimumScaleFactor(0.5)
                        Text("km/h").font(.system(size: 24, weight: .semibold)).opacity(0.75)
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
    }
    private func bar(_ l: String, _ v: String, _ f: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(l).opacity(0.75); Spacer(); Text(v).font(.dial(24, .bold)) }.font(.system(size: 19, weight: .medium))
            GeometryReader { g in Capsule().opacity(0.18); Capsule().frame(width: max(6, g.size.width * max(0, min(1, f)))) }.frame(height: 9).animation(.easeOut(duration: 0.3), value: f)
        }
    }
}
