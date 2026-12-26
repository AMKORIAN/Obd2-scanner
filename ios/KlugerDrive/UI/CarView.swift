import SwiftUI

func fmt(_ v: Double, _ dp: Int) -> String { v.formatted(.number.precision(.fractionLength(dp))) }

struct TabPills<T: Hashable>: View {
    @Environment(\.palette) private var c
    let items: [(T, String)]; @Binding var selection: T
    @Namespace private var ns
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(items, id: \.0) { v, t in
                    Button { withAnimation(.spring(duration: 0.3)) { selection = v } } label: {
                        Text(t).font(.system(size: 17, weight: selection == v ? .medium : .regular)).foregroundStyle(selection == v ? c.ink : c.dim).padding(.horizontal, 14).frame(height: 44)
                            .overlay(alignment: .bottom) { if selection == v { Capsule().fill(c.ink).frame(height: 2).padding(.horizontal, 14).matchedGeometryEffect(id: "on", in: ns) } }
                    }.buttonStyle(Press()).accessibilityAddTraits(selection == v ? .isSelected : [])
                }
            }
        }.scrollBounceBehavior(.basedOnSize, axes: .horizontal).fixedSize(horizontal: false, vertical: true)
    }
}

struct CarView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        @Bindable var app = app
        VStack(spacing: 9) {
            TabPills(items: CarTab.allCases.map { ($0, $0.rawValue) }, selection: $app.carTab)
            if let r = recorded, ![.records, .service].contains(app.carTab) { RecordedStrip(r: r) }
            Group {
                switch app.carTab {
                case .service: ServiceTab()
                case .records: RecordsTab()
                default:
                    if let r = recorded { tab(CarData(r, economy: app.settings.economy)) }
                    else if app.obd.isLive { tab(CarData(app.obd)) }
                    else if app.records.saving { ProgressView("Saving this session").foregroundStyle(c.dim) }
                    else { ConnectView() }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding(10)
    }
}

extension CarView {
    /// What to show in place of the car: a session picked in Records or, while it isn't connected, the last one.
    private var recorded: Recording? {
        if let v = app.viewing { return v }
        // Choosing an adapter needs the whole screen.
        if app.obd.isLive || app.obd.state == .scanning || app.records.saving { return nil }
        let real = app.records.list.filter { !$0.car.demo }
        return real.first { $0.engineSeconds >= 10 || !$0.seen.isEmpty } ?? real.first
    }
    @ViewBuilder private func tab(_ d: CarData) -> some View {
        switch app.carTab { case .health: HealthTab(d: d); case .codes: CodesTab(d: d); case .sensors: SensorsTab(d: d); default: GaugesTab(d: d) }
    }
}

struct ConnectView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    var body: some View {
        let o = app.obd
        ScrollView {
            VStack(spacing: 12) {
                switch o.state {
                case .connecting(let s): ProgressView().controlSize(.large).padding(.top, 8); Text(s).font(.system(size: 20, weight: .medium)); Text("The first link can take about 10 seconds.").font(.system(size: 15)).foregroundStyle(c.dim); PillButton("Cancel") { o.disconnect() }
                case .scanning:
                    HStack(spacing: 10) { ProgressView(); Text(o.found.isEmpty ? "Looking for your adapter" : "Pick your adapter").font(.system(size: 20, weight: .medium)) }
                    Text("The Vgate usually shows up as IOS-Vlink.").font(.system(size: 15)).foregroundStyle(c.dim)
                    ForEach(o.found.prefix(8)) { a in
                        Button { o.pick(a) } label: { HStack { Image(systemName: a.likely ? "car.fill" : "dot.radiowaves.left.and.right").foregroundStyle(a.likely ? c.accent : c.dim); Text(a.name).font(.system(size: 17, weight: .medium)); Spacer(); if a.likely { Text("OBD adapter").font(.system(size: 14)).foregroundStyle(c.dim) } }.padding(.horizontal, 15).frame(height: 52).background(c.raised, in: .rect(cornerRadius: 12, style: .continuous)) }.buttonStyle(Press())
                    }
                    PillButton("Cancel") { o.disconnect() }
                default:
                    CarStage(paint: app.settings.paint).frame(height: 112)
                    Text(o.state == .off ? "Connect to your Kluger" : "Waiting for the car").font(.system(size: 22, weight: .medium))
                    Text(o.state == .off ? "Plug the adapter in under the steering wheel and turn the ignition on. Don't pair it in iPhone Settings." : o.statusText).font(.system(size: 16)).foregroundStyle(c.dim).multilineTextAlignment(.center).frame(maxWidth: 440)
                    HStack(spacing: 10) { PillButton(o.hasRememberedAdapter ? "Try again" : "Connect", nil, filled: true) { o.connect() }; PillButton("Try the demo car", "play") { o.startDemo(); app.music.useDemo() } }.padding(.top, 4)
                    if o.hasRememberedAdapter { Button("Choose a different adapter") { o.chooseAnother() }.font(.system(size: 15)).foregroundStyle(c.dim).frame(minHeight: 44) }
                }
            }.foregroundStyle(c.ink).padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }.scrollBounceBehavior(.basedOnSize).defaultScrollAnchor(.center).panel()
    }
}

struct GaugesTab: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    let d: CarData
    var body: some View {
        let o = d, rpm = o.value("rpm")
        let layout = tall ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Dial(value: rpm, maximum: 7000, major: 1000, divisor: 1000, redline: Kluger.redline, readout: rpm.map { (Int($0 / 10) * 10).formatted() } ?? "–", unit: "rpm")
            Dial(value: o.value("speed"), maximum: 200, major: 40, readout: o.value("speed").map { "\(Int($0))" } ?? "–", unit: "km/h")
            VStack(spacing: tall ? 11 : 0) {
                let cool = o.value("coolant")
                LevelBar(title: "Coolant", symbol: "thermometer.medium", text: cool.map { "\(Int($0)) °C" } ?? "–", fraction: cool.map { ($0 - 30) / 90 }, tint: (cool ?? 0) >= 105 ? c.bad : nil); gap
                LevelBar(title: o.fuelIsEstimate ? "Fuel (est.)" : "Fuel", symbol: "fuelpump.fill", text: o.rangeKm.map { "\(Int($0)) km" } ?? "–", fraction: o.fuelPercent.map { $0 / 100 }, tint: (o.fuelPercent ?? 100) < 14 ? c.bad : nil); gap
                LevelBar(title: d.live ? "Using" : "Used", symbol: "drop.fill", text: o.fuelUse ?? "–", fraction: o.fuelUseFraction); gap
                LevelBar(title: "Battery", symbol: "bolt.fill", text: o.value("volts").map { "\(fmt($0, 1)) V" } ?? "–", fraction: o.value("volts").map { ($0 - 10) / 6 }, tint: (o.value("volts") ?? 14) < 12.8 ? c.bad : nil); gap
                LevelBar(title: "Throttle", symbol: "pedal.accelerator.fill", text: o.value("throttle").map { "\(Int($0))%" } ?? "–", fraction: o.value("throttle").map { $0 / 100 })
                if d.live, o.fuelIsEstimate { gap; PillButton("Filled up", "fuelpump.fill") { app.settings.tankLitres = Kluger.tankLitres } }
            }.frame(width: tall ? nil : 190)
        }.opacity(d.live ? 1 : 0.6).padding(14).panel()
    }
    @ViewBuilder private var gap: some View { if !tall { Spacer(minLength: 3) } }
}

struct HealthTab: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    let d: CarData
    var body: some View {
        let h = d.health
        let layout = tall ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            VStack(spacing: 8) {
                ScoreRing(score: h?.score, label: "health").frame(maxHeight: tall ? 150 : .infinity)
                Text(note(h)).font(.system(size: 14)).foregroundStyle(c.dim).multilineTextAlignment(.center)
            }.padding(15).frame(maxWidth: tall ? .infinity : 215).panel()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible())], spacing: 12) {
                        ForEach(HealthReport.systems, id: \.self) { s in
                            let v = h?.scores[s]
                            VStack(spacing: 5) {
                                HStack { Text(s).foregroundStyle(c.ink); Spacer(); Text(v.map(String.init) ?? "…").font(.dial(14)).foregroundStyle(c.dim) }.font(.system(size: 14))
                                GeometryReader { g in Capsule().fill(c.raised); Capsule().fill(v.map(c.score) ?? .clear).frame(width: g.size.width * Double(v ?? 0) / 100) }.frame(height: 5)
                            }
                        }
                    }
                    if let r = d.recording, r.partial { Text("This trip was saved before the app kept every sensor, so there's no full health check for it.").font(.system(size: 14)).foregroundStyle(c.dim) }
                    ForEach(h?.findings ?? []) { f in
                        HStack(alignment: .top, spacing: 11) {
                            Image(systemName: [HealthFinding.Level.critical: "exclamationmark.octagon.fill", .warning: "exclamationmark.triangle.fill", .info: "info.circle", .ok: "checkmark.circle.fill"][f.level]!).foregroundStyle(c.level(f.level)).font(.system(size: 17)).frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.title).font(.system(size: 16, weight: .medium)).foregroundStyle(c.ink)
                                if !f.detail.isEmpty { Text(f.detail).foregroundStyle(c.dim) }
                                if !f.advice.isEmpty { Text(f.advice).foregroundStyle(c.ink.opacity(0.85)) }
                            }.font(.system(size: 14))
                        }
                    }
                    Rectangle().fill(c.line).frame(height: 1)
                    HealthHistoryView(points: app.trips.healthPoints)
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }.panel()
        }
    }
    private func note(_ h: HealthReport?) -> String {
        guard let h else { return d.live ? "Gathering data" : "No health check in this session" }
        if h.confidence < 0.6 { return d.live ? "Early reading. A warm engine and a short drive sharpen it." : "A short or cold session, so take it as a rough guide." }
        return d.live ? "Based on this drive and the car's fault memory." : "As it was at the end of this session."
    }
}

struct CodesTab: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @State private var confirm = false
    let d: CarData
    var body: some View {
        let o = app.obd, f = d.faults
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    Text(f.scannedAt == nil ? (!d.live ? "Codes weren't read" : o.isScanningCodes ? "Reading codes" : "Not read yet") : f.stored.isEmpty && f.pending.isEmpty ? (d.recording?.seen.isEmpty == false ? "No codes left at the end" : "No trouble codes") : "\(f.stored.count) stored, \(f.pending.count) pending").font(.system(size: 20, weight: .medium)).foregroundStyle(c.ink)
                    Spacer()
                    if d.live, o.isScanningCodes { ProgressView() }
                    if d.live { PillButton("Scan", "arrow.clockwise") { Task { await o.scanCodes() } } }
                    if d.live, !(f.stored + f.pending).isEmpty { PillButton("Clear", "trash", tint: c.bad) { confirm = true } }
                }
                if d.live, let e = o.codeError { Text(e).font(.system(size: 15)).foregroundStyle(c.bad) }
                ForEach(f.stored, id: \.self) { CodeRow(code: DTCDatabase.describe($0), kind: "Stored", permanent: f.permanent.contains($0)) }
                ForEach(f.pending.filter { !f.stored.contains($0) }, id: \.self) { CodeRow(code: DTCDatabase.describe($0), kind: "Pending", permanent: false) }
                ForEach((d.recording?.seen ?? []).filter { !(f.stored + f.pending).contains($0) }, id: \.self) { CodeRow(code: DTCDatabase.describe($0), kind: f.permanent.contains($0) ? "Permanent" : "Seen earlier in this session", permanent: false) }
                if let m = f.monitors {
                    Text("Self-checks").font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink).padding(.top, 6)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(m.monitors) { x in Label { Text(x.name).foregroundStyle(c.ink) } icon: { Image(systemName: x.complete ? "checkmark.circle.fill" : "clock").foregroundStyle(x.complete ? c.good : c.dim) }.font(.system(size: 15)) }
                    }
                }
            }.padding(15)
        }.panel()
        .confirmationDialog("Clear all codes?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Clear codes", role: .destructive) { Task { await o.clearCodes() } }
        } message: { Text("Do this with the engine off and the ignition on. It also resets the car's self-checks, so avoid it just before a roadworthy. Note the codes first.") }
    }
}

struct CodeRow: View {
    @Environment(\.palette) private var c
    let code: TroubleCode, kind: String, permanent: Bool
    @State private var open = false
    var body: some View {
        let tint = [TroubleCode.Severity.low: c.dim, .moderate: c.warn, .high: c.bad][code.severity]!
        Button { withAnimation(.spring(duration: 0.3)) { open.toggle() } } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 13) {
                    Text(code.code).font(.dial(17, .bold)).foregroundStyle(tint)
                    VStack(alignment: .leading, spacing: 1) { Text(code.title).font(.system(size: 16, weight: .medium)).foregroundStyle(c.ink).lineLimit(open ? nil : 1); Text("\(kind)\(permanent ? ", permanent" : "") · \(code.severity.label) severity").font(.system(size: 14)).foregroundStyle(c.dim) }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 14, weight: .bold)).foregroundStyle(c.dim).rotationEffect(.degrees(open ? 180 : 0))
                }
                if open {
                    VStack(alignment: .leading, spacing: 7) {
                        if !code.causes.isEmpty { Text("Likely causes").fontWeight(.semibold); ForEach(code.causes, id: \.self) { Text("•  \($0)").foregroundStyle(c.dim) } }
                        Text("What to do").fontWeight(.semibold); Text(code.fix).foregroundStyle(c.dim)
                        if let n = code.note { Text("On your Kluger").fontWeight(.semibold); Text(n).foregroundStyle(c.dim) }
                    }.font(.system(size: 15)).foregroundStyle(c.ink)
                }
            }.multilineTextAlignment(.leading).padding(13).frame(maxWidth: .infinity, alignment: .leading).background(c.raised, in: .rect(cornerRadius: 12, style: .continuous))
        }.buttonStyle(Press())
    }
}

struct SensorsTab: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @State private var category = "All"
    let d: CarData
    var body: some View {
        let o = app.obd
        let all = PIDTable.definitions.values.filter { !d.live || o.supported.contains($0.pid) }.sorted { $0.pid < $1.pid }.flatMap(\.signals).filter { d.numbers[$0.key] != nil || d.texts[$0.key] != nil }
        let cats = ["All"] + Array(Set(all.map(\.category))).sorted()
        VStack(spacing: 8) {
            TabPills(items: cats.map { ($0, $0) }, selection: $category)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 9)], spacing: 9) {
                    ForEach(all.filter { category == "All" || $0.category == category }) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.short).font(.system(size: 14)).foregroundStyle(c.dim).lineLimit(1)
                            if let v = d.numbers[s.key] {
                                HStack(alignment: .firstTextBaseline, spacing: 4) { Text(fmt(v, s.decimals)).font(.dial(20)).foregroundStyle(c.ink); Text(s.unit).font(.system(size: 13)).foregroundStyle(c.dim) }
                                Sparkline(values: d.history[s.key] ?? [], color: c.accent).frame(height: 24)
                                if let r = d.recording?.stats[s.key] { Text("\(fmt(r.min, s.decimals)) to \(fmt(r.max, s.decimals))").font(.system(size: 13)).foregroundStyle(c.dim) }
                            } else { Text(d.texts[s.key] ?? "").font(.system(size: 15, weight: .medium)).foregroundStyle(c.ink).lineLimit(2).frame(maxHeight: .infinity, alignment: .top) }
                        }.padding(12).frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading).panel(16).accessibilityElement(children: .combine).accessibilityHint(s.name)
                    }
                }
                Text(d.live ? "\(all.count) readings · \(fmt(o.readsPerSecond, 0)) a second, all being recorded" : "\(all.count) readings. Each shows the last value, then the lowest and highest.").font(.system(size: 14)).foregroundStyle(c.dim).padding(8)
            }
        }
    }
}

struct ServiceTab: View {
    @Environment(AppModel.self) private var app
    private var about: String {
        guard let o = app.settings.odo else { return "Enter it once and your trips are added on" }
        return o.fromCar ? "Read from the car" : "Estimate. Drives without the adapter aren't counted."
    }
    @Environment(\.palette) private var c
    @State private var editing: ServiceItem?
    @State private var askOdo = false
    @State private var text = ""
    var body: some View {
        let odo = app.settings.odometer
        ScrollView {
            VStack(spacing: 9) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) { Text(odo.map { "\(app.settings.odo?.fromCar == true ? "" : "About ")\(Int($0).formatted()) km" } ?? "Odometer not set").font(.dial(20)).foregroundStyle(c.ink); Text(about).font(.system(size: 14)).foregroundStyle(c.dim) }
                    Spacer()
                    PillButton(odo == nil ? "Enter odometer" : "Update", "pencil", filled: odo == nil) { text = odo.map { "\(Int($0))" } ?? ""; askOdo = true }
                }
                ForEach(ServiceItem.all) { m in
                    let last = app.settings.serviced[m.id], left = odo.flatMap { o in last.map { m.every - (o - $0) } }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(m.name).font(.system(size: 16, weight: .medium)).foregroundStyle(c.ink)
                            Text(left.map { $0 < 0 ? "Overdue by \(Int(-$0).formatted()) km" : "\(Int($0).formatted()) km to go" } ?? "Every \(Int(m.every).formatted()) km\(m.note.map { ". \($0)" } ?? "")").font(.system(size: 14)).foregroundStyle((left ?? 1) < 0 ? c.bad : c.dim)
                            if let l = left { GeometryReader { g in Capsule().fill(c.raised); Capsule().fill(l < 0 ? c.bad : l < m.every * 0.1 ? c.warn : c.good).frame(width: g.size.width * max(0.02, min(1, 1 - l / m.every))) }.frame(height: 5) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        PillButton("Done", "checkmark") { text = odo.map { "\(Int($0))" } ?? ""; editing = m }
                    }.padding(12).background(c.raised.opacity(0.45), in: .rect(cornerRadius: 12, style: .continuous))
                }
            }.padding(14)
        }.panel()
        .alert("Odometer", isPresented: $askOdo) { TextField("Kilometres", text: $text).keyboardType(.numberPad); Button("Save") { if let v = Double(text), v > 0 { app.setOdometer(v) } }; Button("Cancel", role: .cancel) {} } message: { Text("Copy it from the dash. Trips after this are added on.") }
        .alert(editing?.name ?? "", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { m in
            TextField("Kilometres when done", text: $text).keyboardType(.numberPad)
            Button("Save") { if let v = Double(text) { app.settings.serviced[m.id] = v } }; Button("Cancel", role: .cancel) {}
        } message: { _ in Text("What did the odometer read when this was last done?") }
    }
}
