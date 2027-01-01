import MessageUI
import SwiftUI

struct Shell: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        let pal = Palette(night: app.isNight)
        GeometryReader { g in
            let tall = g.size.height > g.size.width
            // With the camera on the dock's side, the far edge is free to use.
            let islandLeft = !tall && UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.interfaceOrientation == .landscapeRight
            ZStack {
                pal.ground.ignoresSafeArea()
                let layout = tall ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
                layout {
                    if tall { content; Dock() } else { Dock(); content.padding(.trailing, islandLeft ? 8 : 0).ignoresSafeArea(edges: islandLeft ? .trailing : []) }
                }
                VStack { AlertBanner(); Spacer() }
                VoiceOverlay()
                if app.screen == .headup { HeadUpView().transition(.opacity) }
                if app.booting { BootView().transition(.opacity) }
            }
            .environment(\.tall, tall)
            .environment(\.calm, app.heat.calm)
        }
        .environment(\.palette, pal)
        .preferredColorScheme(pal.night ? .dark : .light)
        .tint(pal.fill)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .sheet(item: $app.draft) { MessageSheet(draft: $0).ignoresSafeArea() }
    }

    /// The next turn has a strip of its own under the page, so it never sits on top of a button.
    private var content: some View {
        let strip = app.nav.isDriving && ![.maps, .dashboard, .headup].contains(app.screen)
        return VStack(spacing: 0) {
            page
            if app.road.ahead != nil, ![.maps, .dashboard, .headup].contains(app.screen) { CameraChip(wide: true).padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 6) }
            else if strip { TurnStrip().padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 6) }
        }
    }
    @ViewBuilder private var page: some View {
        ZStack {
            switch app.screen {
            case .dashboard, .headup: DashboardView()
            case .grid: AppGrid()
            case .maps: MapsView()
            case .phone: PhoneView()
            case .messages: MessagesView()
            case .music: MusicView()
            case .calendar: CalendarView()
            case .kluger: CarView()
            case .fuel: FuelView()
            case .trips: TripsView()
            case .weather: WeatherView()
            case .settings: SettingsView()
            }
        }
        .id(app.screen)
        .transition(.scale(scale: 0.94).combined(with: .opacity))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The bar that never goes away: time, recent apps, voice and home.
struct Dock: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    var body: some View {
        let home = app.screen == .dashboard
        let layout = tall ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            TimelineView(.everyMinute) { t in
                VStack(spacing: 1) {
                    Text(clockText(t.date)).font(.system(size: 18, weight: .medium)).monospacedDigit().foregroundStyle(c.ink)
                    if let w = app.weather.forecast { Text("\(Int(w.temp.rounded()))°").font(.system(size: 13)).foregroundStyle(c.dim) }
                }
            }.frame(width: 60)
            Spacer(minLength: 2)
            item(home ? "square.grid.2x2" : "house", home ? "All apps" : "Dashboard", on: app.screen == .grid) { app.open(home ? .grid : .dashboard) }
            Spacer(minLength: 2)
            ForEach(app.recents) { s in
                item(s.symbol, s.name, on: app.screen == s) { app.open(s) }
                Spacer(minLength: 2)
            }
            item("mic", "Voice", on: app.voice.visible) { app.voice.toggle() }
        }
        .padding(tall ? .horizontal : .vertical, 10)
        .frame(width: tall ? nil : 70, height: tall ? 66 : nil)
        .frame(maxWidth: tall ? .infinity : nil, maxHeight: tall ? nil : .infinity)
        .overlay(alignment: tall ? .top : .trailing) { Rectangle().fill(c.line).frame(width: tall ? nil : 1, height: tall ? 1 : nil).ignoresSafeArea() }
    }
    private func item(_ s: String, _ label: String, on: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: s).font(.system(size: 23, weight: on ? .medium : .light)).foregroundStyle(on ? c.ink : c.dim).frame(width: 54, height: 48)
                .background { if on { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.raised) } }
        }.buttonStyle(Press()).accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct AppIcon: View {
    @Environment(\.palette) private var c
    let screen: Screen, size: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(LinearGradient(colors: c.night ? [Color(hex: 0x2B2E33), Color(hex: 0x131416)] : [.white, Color(hex: 0xE4E6EA)], startPoint: .top, endPoint: .bottom))
            .overlay { RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(c.night ? 0.22 : 1), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }
            .overlay { Image(systemName: screen.symbol).font(.system(size: size * 0.40, weight: .light)).foregroundStyle(c.ink) }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(c.night ? 0 : 0.10), radius: 8, y: 4)
    }
}

struct AppGrid: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    var body: some View {
        GeometryReader { g in
            let cols = tall ? 3 : 6, rows = CGFloat((Screen.apps.count + cols - 1) / cols)
            let icon = min(g.size.width / CGFloat(cols) * 0.62, (g.size.height / rows) * 0.56, 92)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: cols), spacing: 0) {
                ForEach(Screen.apps) { s in
                    Button { app.open(s) } label: {
                        VStack(spacing: 10) {
                            AppIcon(screen: s, size: icon)
                            Text(s.name).font(.system(size: 15)).foregroundStyle(c.ink)
                        }.frame(maxWidth: .infinity).frame(height: g.size.height / rows)
                    }.buttonStyle(Press())
                }
            }
        }.padding(.horizontal, 10)
    }
}

/// The next turn, below whatever page is open. Tap it for the map.
struct TurnStrip: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let nav = app.nav
        Button { app.open(.maps) } label: {
            HStack(spacing: 10) {
                Image(systemName: nav.offRoute ? "arrow.triangle.2.circlepath" : nav.turnAround ? "arrow.uturn.down" : nav.turn?.symbol ?? "arrow.up").font(.system(size: 18, weight: .semibold))
                Text(nav.offRoute ? "New route" : nav.turnAround ? "Turn around" : Maneuver.distance(nav.toTurn)).font(.dial(17)).fixedSize()
                Text(nav.offRoute ? "Finding the best way from here" : nav.turnAround ? "When it's safe" : nav.turn?.text ?? "Follow the route").font(.system(size: 15)).lineLimit(1).minimumScaleFactor(0.85).opacity(0.9)
                Spacer(minLength: 0)
                Image(systemName: "map").font(.system(size: 15)).opacity(0.8)
            }.foregroundStyle(.white).padding(.horizontal, 16).frame(maxWidth: .infinity).frame(height: 40)
                .background(Color(hex: 0x2B57D0), in: .rect(cornerRadius: 12, style: .continuous)).contentShape(.rect)
        }.buttonStyle(Press()).accessibilityHint("Opens the map")
    }
}

struct AlertBanner: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        ZStack {
            if let a = app.obd.alert {
                HStack(spacing: 14) {
                    Image(systemName: a.symbol).font(.system(size: 25, weight: .regular)).foregroundStyle(a.critical ? c.bad : c.ink)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title).font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink)
                        if !a.detail.isEmpty { Text(a.detail).font(.system(size: 14)).foregroundStyle(c.dim) }
                    }
                    Spacer(minLength: 6)
                    if a.symbol == "fuelpump.fill" { PillButton("Find petrol", filled: true) { app.obd.alert = nil; app.petrol() } }
                    Button { app.obd.alert = nil } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(c.dim).frame(width: 44, height: 44) }.accessibilityLabel("Dismiss")
                }
                .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8).frame(maxWidth: 520)
                .background(c.night ? Color(hex: 0x202226) : .white, in: .rect(cornerRadius: 16, style: .continuous)).shadow(color: .black.opacity(0.35), radius: 16, y: 6)
                .padding(10).transition(.move(edge: .top).combined(with: .opacity))
                .task(id: a.id) { try? await Task.sleep(for: .seconds(a.critical ? 15 : 7)); if app.obd.alert?.id == a.id { app.obd.alert = nil } }
            }
        }.animation(.spring(duration: 0.4), value: app.obd.alert)
    }
}

struct VoiceOverlay: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        ZStack(alignment: .bottom) {
            if app.voice.visible {
                Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { app.voice.dismiss() }
                VStack(spacing: 14) {
                    TimelineView(.animation(paused: app.voice.state != .listening)) { t in
                        HStack(spacing: 5) {
                            ForEach(0..<13, id: \.self) { i in
                                let x = t.date.timeIntervalSinceReferenceDate * 5 + Double(i) * 0.7, edge = 1 - abs(Double(i) - 6) / 8
                                Capsule().fill(c.accent).frame(width: 4, height: 6 + 46 * edge * (0.12 + app.voice.level) * (0.6 + 0.4 * sin(x)))
                            }
                        }.frame(height: 54)
                    }
                    switch app.voice.state {
                    case .listening:
                        Text(app.voice.heard.isEmpty ? "Listening…" : app.voice.heard).font(.system(size: 23, weight: .medium)).foregroundStyle(c.ink)
                        if app.voice.heard.isEmpty { Text("“Take me home”  ·  “Find petrol”  ·  “How's my car?”").font(.system(size: 15)).foregroundStyle(c.dim) }
                    case .answered(let s), .failed(let s): Text(s).font(.system(size: 20, weight: .medium)).foregroundStyle(c.ink)
                    default: Text(app.voice.heard).font(.system(size: 23, weight: .medium)).foregroundStyle(c.dim)
                    }
                }.multilineTextAlignment(.center).padding(22).frame(maxWidth: 560).panel(18).padding(16).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).animation(.spring(duration: 0.35), value: app.voice.state)
    }
}

/// Start-up: the headlights come on in the dark, then the light comes up on the car.
struct BootView: View {
    @Environment(AppModel.self) private var app
    @State private var lights = false
    @State private var lit = false
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 6) {
                ZStack {
                    CarStage(paint: app.settings.paint, lights: false).brightness(lit ? 0 : -0.55).opacity(lit ? 1 : lights ? 0.55 : 0)
                    CarStage(paint: app.settings.paint, lights: true).mask(alignment: .leading) { LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: UnitPoint(x: lit ? 1.6 : 0.24, y: 0.5)) }.opacity(lights ? 1 : 0)
                }.frame(maxWidth: 520, maxHeight: 220).padding(.horizontal, 26)
                Text(greeting).font(.system(size: 24, weight: .light)).foregroundStyle(.white).opacity(lit ? 1 : 0).offset(y: lit ? 0 : 8)
            }
        }
        .environment(\.palette, Palette(night: true))
        .contentShape(.rect).onTapGesture { finish() }
        .task {
            try? await Task.sleep(for: .seconds(0.25))
            withAnimation(.easeOut(duration: 0.18)) { lights = true }
            try? await Task.sleep(for: .seconds(0.7))
            withAnimation(.easeInOut(duration: 0.9)) { lit = true }
            try? await Task.sleep(for: .seconds(1.5))
            finish()
        }
    }
    private func finish() { withAnimation(.easeInOut(duration: 0.5)) { app.booting = false } }
    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        let g = h < 5 ? "Good evening" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
        return app.settings.name.isEmpty ? g : "\(g), \(app.settings.name)"
    }
}

struct MessageSheet: UIViewControllerRepresentable {
    let draft: AppModel.Draft
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> C { C { dismiss() } }
    func makeUIViewController(context: Context) -> UIViewController {
        guard MFMessageComposeViewController.canSendText() else {
            let a = UIHostingController(rootView: VStack(spacing: 12) { Text("Messages isn't set up on this device.").font(.headline); Button("Close") { dismiss() } })
            return a
        }
        let m = MFMessageComposeViewController()
        m.recipients = [draft.number]; m.body = draft.body; m.messageComposeDelegate = context.coordinator
        return m
    }
    func updateUIViewController(_ v: UIViewController, context: Context) {}
    final class C: NSObject, MFMessageComposeViewControllerDelegate {
        let done: () -> Void
        init(_ d: @escaping () -> Void) { done = d }
        func messageComposeViewController(_ c: MFMessageComposeViewController, didFinishWith r: MessageComposeResult) { done() }
    }
}
