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
                WallpaperView(wallpaper: app.settings.wallpaper, night: pal.night).animation(.easeInOut(duration: 0.8), value: app.settings.wallpaper)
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
        }
        .environment(\.palette, pal)
        .preferredColorScheme(pal.night ? .dark : .light)
        .tint(pal.amber)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .sheet(item: $app.draft) { MessageSheet(draft: $0).ignoresSafeArea() }
    }

    @ViewBuilder private var content: some View {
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
            case .trips: TripsView()
            case .weather: WeatherView()
            case .settings: SettingsView()
            }
        }
        .id(app.screen)
        .transition(.scale(scale: 0.94).combined(with: .opacity))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { if app.nav.isDriving, ![.maps, .dashboard, .headup].contains(app.screen) { TurnPill().padding(.top, 8) } }
    }
}

/// The bar that never goes away: time, recent apps, voice and home.
struct Dock: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    var body: some View {
        let layout = tall ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            TimelineView(.everyMinute) { t in
                VStack(spacing: 2) {
                    Text(clockText(t.date)).font(.system(size: 19, weight: .semibold)).monospacedDigit().foregroundStyle(c.ink)
                    HStack(spacing: 4) {
                        Image(systemName: app.obd.isLive ? "car.fill" : "car").foregroundStyle(app.obd.isLive ? c.good : c.dim)
                        if let w = app.weather.forecast { Text("\(Int(w.temp.rounded()))°").foregroundStyle(c.dim) }
                    }.font(.system(size: 12, weight: .semibold))
                }
            }.frame(width: 62)
            Spacer(minLength: 4)
            ForEach(app.recents) { s in
                Button { app.open(s) } label: { AppIcon(screen: s, size: 46).overlay(alignment: tall ? .bottom : .leading) {
                    if app.screen == s { Capsule().fill(c.amber).frame(width: tall ? 18 : 4, height: tall ? 4 : 18).offset(x: tall ? 0 : -9, y: tall ? 8 : 0) }
                } }.buttonStyle(Press()).accessibilityLabel(s.name)
                Spacer(minLength: 4)
            }
            dockButton("mic.fill", "Voice", on: app.voice.visible) { app.voice.toggle() }
            Spacer(minLength: 4)
            dockButton(app.screen == .dashboard ? "square.grid.2x2.fill" : "rectangle.split.2x1.fill", app.screen == .dashboard ? "All apps" : "Dashboard", on: false) { app.open(app.screen == .dashboard ? .grid : .dashboard) }
        }
        .padding(tall ? .horizontal : .vertical, 10)
        .frame(width: tall ? nil : 74, height: tall ? 70 : nil)
        .frame(maxWidth: tall ? .infinity : nil, maxHeight: tall ? nil : .infinity)
        .background { c.panel.ignoresSafeArea() }
    }
    private func dockButton(_ s: String, _ label: String, on: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: s).font(.system(size: 21, weight: .semibold)).foregroundStyle(on ? c.amber : c.ink).frame(width: 50, height: 46).background(c.raised, in: .rect(cornerRadius: 13, style: .continuous)) }
            .buttonStyle(Press()).accessibilityLabel(label)
    }
}

struct AppIcon: View {
    let screen: Screen, size: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(LinearGradient(colors: screen.colours.map(Color.init(hex:)), startPoint: .top, endPoint: .bottom))
            .overlay {
                if screen == .calendar {
                    VStack(spacing: -size * 0.03) {
                        Text(Date().formatted(.dateTime.weekday(.abbreviated)).uppercased()).font(.system(size: size * 0.17, weight: .bold)).foregroundStyle(Color(hex: 0xC2402B))
                        Text(Date().formatted(.dateTime.day())).font(.system(size: size * 0.46, weight: .medium)).foregroundStyle(Color(hex: 0x1F262C))
                    }
                } else {
                    Image(systemName: screen.symbol).font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(screen == .headup ? Color(hex: 0xFFB454) : .white)
                }
            }
            .overlay { RoundedRectangle(cornerRadius: size * 0.25, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1) }
            .frame(width: size, height: size)
    }
}

struct AppGrid: View {
    @Environment(AppModel.self) private var app
    @Environment(\.tall) private var tall
    var body: some View {
        GeometryReader { g in
            let cols = tall ? 3 : 5, rows = CGFloat((Screen.apps.count + cols - 1) / cols)
            let icon = min(g.size.width / CGFloat(cols) * 0.60, (g.size.height / rows) * 0.56, 96)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: cols), spacing: 0) {
                ForEach(Screen.apps) { s in
                    Button { app.open(s) } label: {
                        VStack(spacing: 8) {
                            AppIcon(screen: s, size: icon).shadow(color: .black.opacity(0.28), radius: 9, y: 4)
                            Text(s.name).font(.system(size: 15, weight: .medium)).foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 4)
                        }.frame(maxWidth: .infinity).frame(height: g.size.height / rows)
                    }.buttonStyle(Press())
                }
            }
        }.padding(.horizontal, 10)
    }
}

/// Next turn, shown over other apps.
struct TurnPill: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if let t = app.nav.turn {
            Button { app.open(.maps) } label: {
                HStack(spacing: 10) {
                    Image(systemName: t.symbol).font(.system(size: 20, weight: .bold))
                    Text(Maneuver.distance(app.nav.toTurn)).font(.dial(17))
                    Text(t.text).font(.system(size: 15)).lineLimit(1).opacity(0.85)
                }.foregroundStyle(.white).padding(.horizontal, 18).frame(height: 44).frame(maxWidth: 420).fixedSize(horizontal: false, vertical: true)
                    .background(Color(hex: 0x14604F), in: .capsule).shadow(color: .black.opacity(0.35), radius: 10, y: 3)
            }.buttonStyle(Press()).padding(.horizontal, 16)
        }
    }
}

struct AlertBanner: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        ZStack {
            if let a = app.obd.alert {
                HStack(spacing: 14) {
                    Image(systemName: a.symbol).font(.system(size: 26, weight: .semibold)).foregroundStyle(a.critical ? c.bad : c.amber)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(c.ink)
                        if !a.detail.isEmpty { Text(a.detail).font(.system(size: 14)).foregroundStyle(c.dim) }
                    }
                    Spacer(minLength: 6)
                    if a.symbol == "fuelpump.fill" { PillButton("Find petrol", filled: true) { app.obd.alert = nil; Task { await app.nearby("petrol station", "Petrol") } } }
                    Button { app.obd.alert = nil } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(c.dim).frame(width: 44, height: 44) }.accessibilityLabel("Dismiss")
                }
                .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8).frame(maxWidth: 520)
                .background(c.night ? Color(hex: 0x1B232B) : .white, in: .rect(cornerRadius: 22, style: .continuous)).shadow(color: .black.opacity(0.35), radius: 16, y: 6)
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
                                Capsule().fill(c.amber).frame(width: 5, height: 6 + 46 * edge * (0.12 + app.voice.level) * (0.6 + 0.4 * sin(x)))
                            }
                        }.frame(height: 54)
                    }
                    switch app.voice.state {
                    case .listening:
                        Text(app.voice.heard.isEmpty ? "Listening…" : app.voice.heard).font(.system(size: 23, weight: .semibold)).foregroundStyle(c.ink)
                        if app.voice.heard.isEmpty { Text("“Take me home”  ·  “Find petrol”  ·  “How's my car?”").font(.system(size: 15)).foregroundStyle(c.dim) }
                    case .answered(let s), .failed(let s): Text(s).font(.system(size: 20, weight: .medium)).foregroundStyle(c.ink)
                    default: Text(app.voice.heard).font(.system(size: 23, weight: .semibold)).foregroundStyle(c.dim)
                    }
                }.multilineTextAlignment(.center).padding(22).frame(maxWidth: 560).panel(28).padding(16).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).animation(.spring(duration: 0.35), value: app.voice.state)
    }
}

/// Start-up: the dials light and the needle sweeps, like the Kluger's own cluster at ignition.
struct BootView: View {
    @Environment(AppModel.self) private var app
    @State private var v = 0.0
    @State private var lit = false
    var body: some View {
        ZStack {
            Color(hex: 0x06090C).ignoresSafeArea()
            VStack(spacing: 14) {
                Dial(value: v, maximum: 7000, major: 1000, divisor: 1000, redline: Kluger.redline, readout: "V6", unit: "3.3 litre").frame(width: 230, height: 230)
                Text(greeting).font(.system(size: 22, weight: .medium)).foregroundStyle(Color(hex: 0xF5F0E6))
            }.opacity(lit ? 1 : 0)
        }
        .environment(\.palette, Palette(night: true))
        .onTapGesture { finish() }
        .task {
            withAnimation(.easeOut(duration: 0.45)) { lit = true }
            try? await Task.sleep(for: .seconds(0.4))
            withAnimation(.easeInOut(duration: 0.7)) { v = 7000 }
            try? await Task.sleep(for: .seconds(0.8))
            withAnimation(.easeInOut(duration: 0.7)) { v = 0 }
            try? await Task.sleep(for: .seconds(0.8))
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
