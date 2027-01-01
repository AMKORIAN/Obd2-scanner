import SwiftUI

@main struct KlugerDriveApp: App {
    /// Siri uses the same one.
    @State private var app = AppModel.shared
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Shell().environment(app).onAppear {
                app.start()
                #if DEBUG
                Preview.apply(app)
                #endif
            }
            .onChange(of: phase) { _, p in if p == .active { app.resumed() } else if p == .background { app.suspended() } }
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
        if a.contains("-demo") { app.obd.startDemo(); app.music.useDemo(); if !a.contains("-selftest") { app.fuel.useDemo() } }
        if let v = value("-look") { app.settings.appearance = v == "day" ? .day : .night }
        if let v = value("-paint").flatMap(Paint.init) { app.settings.paint = v }
        if a.contains("-selftest") { Task { await SelfTest.run(app) } }
        if let s = value("-screen").flatMap(Screen.init) { app.booting = false; app.screen = s }
        if let t = value("-tab") { app.carTab = CarTab.allCases.first { $0.rawValue.lowercased() == t } ?? .gauges }
        if let t = value("-tab").flatMap({ v in FuelTab.allCases.first { $0.rawValue.lowercased() == v } }) { app.fuelTab = t }
        if a.contains("-records") {
            Task {
                // Shows the newest recording, whoever's car it is.
                try? await Task.sleep(for: .seconds(2))
                if app.carTab != .records { app.viewing = app.records.list.first }
            }
        }
        if a.contains("-hot") { app.heat.pretend = .serious }
        if a.contains("-history") {
            app.trips.pretend = (0..<14).map { i in
                let x = Double(i), wobble = sin(x * 2.3)
                return HealthPoint(id: UUID(), date: Date().addingTimeInterval((x - 14) * 86_400 * 2.5), km: 9, health: TripHealth(score: 91 - i + Int(wobble * 2), systems: [:], confidence: 1, trim1: 1.5 + x * 0.65 + wobble * 0.6, trim2: 1.2 + wobble * 0.7, volts: 14.1 + wobble * 0.05, stored: i > 9 ? ["P0171"] : [], pending: []))
            }
        }
        if a.contains("-receipt") {
            Task {
                try? await Task.sleep(for: .seconds(3))
                let d = (try? await FuelService.read(SelfTest.receipt())) ?? ReceiptDraft()
                app.fillUp = FillUp(purchase: FuelPurchase(date: d.date ?? Date(), station: d.station ?? "", fuel: d.fuel, litres: d.litres ?? 0, total: d.total ?? 0, scanned: true), checked: d.checked, hasDate: d.date != nil)
            }
        }
        if let q = value("-say") { Task { try? await Task.sleep(for: .seconds(4)); app.voice.run(q) } }
        if let q = value("-drive") {
            Task {
                try? await Task.sleep(for: .seconds(4))
                if a.contains("-miss") { app.nav.missNext = 1 }
                if let p = await app.nav.bestMatch(q) { await app.nav.choose(p); if !a.contains("-choose") { app.nav.start(preview: true) } }
            }
        }
    }
}
#endif
