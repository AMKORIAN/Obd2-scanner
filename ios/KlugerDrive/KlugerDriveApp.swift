import SwiftUI

@main struct KlugerDriveApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Shell().environment(app).onAppear {
                app.start()
                #if DEBUG
                Preview.apply(app)
                #endif
            }
            .onChange(of: phase) { _, p in if p == .active { app.resumed() } else if p == .background { app.music.suspended() } }
            .onOpenURL { app.music.spotify.open($0) }
        }
    }
}

#if DEBUG
/// Launch arguments used by the automated screenshot run, e.g. `-demo -screen maps`.
@MainActor enum Preview {
    static func apply(_ app: AppModel) {
        let a = ProcessInfo.processInfo.arguments
        func value(_ k: String) -> String? { a.firstIndex(of: k).flatMap { a.indices.contains($0 + 1) ? a[$0 + 1] : nil } }
        if a.contains("-land"), let w = UIApplication.shared.connectedScenes.first as? UIWindowScene { w.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) }
        if a.contains("-demo") { app.obd.startDemo(); app.music.useDemo() }
        if let v = value("-look") { app.settings.appearance = v == "day" ? .day : .night }
        if let v = value("-paint").flatMap(Paint.init) { app.settings.paint = v }
        if a.contains("-selftest") { Task { await SelfTest.run(app) } }
        if let s = value("-screen").flatMap(Screen.init) { app.booting = false; app.screen = s }
        if let t = value("-tab") { app.carTab = CarTab.allCases.first { $0.rawValue.lowercased() == t } ?? .gauges }
        if let q = value("-say") { Task { try? await Task.sleep(for: .seconds(4)); app.voice.run(q) } }
        if let q = value("-drive") {
            Task {
                try? await Task.sleep(for: .seconds(4))
                if let p = await app.nav.bestMatch(q) { await app.nav.choose(p); if !a.contains("-choose") { app.nav.start(preview: true) } }
            }
        }
    }
}
#endif
