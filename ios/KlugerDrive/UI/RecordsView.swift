import SwiftUI

/// What the Kluger screen shows: the car right now, or a recorded session.
@MainActor struct CarData {
    var numbers: [String: Double], texts: [String: String], history: [String: [Double]]
    var faults: FaultState, health: HealthReport?
    var fuelPercent: Double?, fuelIsEstimate = false, rangeKm: Double?, fuelUse: String?, fuelUseFraction: Double?
    /// Nil when it's live.
    var recording: Recording?
    var live: Bool { recording == nil }
    func value(_ k: String) -> Double? { numbers[k] }

    init(_ o: OBDManager) {
        numbers = o.readings.numbers; texts = o.readings.texts; history = o.history; faults = o.faults; health = o.health
        fuelPercent = o.fuelPercent; fuelIsEstimate = o.fuelIsEstimate; rangeKm = o.rangeKm
        fuelUse = o.litresPer100.map { "\(fmt($0, 1)) L/100" } ?? Kluger.litresPerHour(o.readings).map { "\(fmt($0, 1)) L/h" }
        fuelUseFraction = o.litresPer100.map { $0 / 30 }
    }
    init(_ r: Recording, economy: Double) {
        numbers = r.stats.mapValues(\.last); texts = r.texts; history = r.trace; faults = r.faults; health = r.health; recording = r
        fuelPercent = numbers["fuelLevel"]
        rangeKm = fuelPercent.map { $0 / 100 * Kluger.tankLitres / max(6, economy) * 100 }
        let e = r.km > 1 ? r.trip?.economy : nil
        fuelUse = e.map { "\(fmt($0, 1)) L/100" }; fuelUseFraction = e.map { $0 / 30 }
    }
}

/// Says that what's below was recorded, and when, so it's never taken for the car right now.
struct RecordedStrip: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    let r: Recording
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath").font(.system(size: 17)).foregroundStyle(c.dim)
            VStack(alignment: .leading, spacing: 1) {
                Text("Recorded \(r.end.formatted(.dateTime.weekday().day().month().hour().minute()))").font(.system(size: 15, weight: .medium)).foregroundStyle(c.ink)
                Text(r.title + (r.car.demo ? ", demo car" : "") + (app.viewing == nil ? ". \(app.obd.statusText)." : "")).font(.system(size: 13)).foregroundStyle(c.dim)
            }.lineLimit(1)
            Spacer(minLength: 4)
            if app.viewing != nil { PillButton("Close", "xmark") { app.viewing = nil } }
            else if case .connecting = app.obd.state { ProgressView() }
            else { PillButton("Connect", filled: true) { app.obd.connect() } }
        }.padding(.horizontal, 14).padding(.vertical, 5).panel(14)
    }
}

/// Every session with the car, by day. Tap one to look at it, or choose some to export.
struct RecordsTab: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @State private var picking = false
    @State private var picked: Set<UUID> = []
    @State private var exporting = false
    @State private var confirm = false

    private var all: [Recording] { (app.records.now.map { [$0] } ?? []) + app.records.list }
    private var days: [(day: Date, list: [Recording])] {
        Dictionary(grouping: all) { Calendar.current.startOfDay(for: $0.start) }.map { ($0.key, $0.value) }.sorted { $0.day > $1.day }
    }

    var body: some View {
        VStack(spacing: 8) {
            header
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(days, id: \.day) { d in
                        dayRow(d.day, d.list)
                        ForEach(d.list) { row($0) }
                    }
                }.padding(.bottom, 6)
                if all.isEmpty { EmptyNote(symbol: "externaldrive", title: "Nothing recorded yet", detail: "Connect the adapter and everything the car reports is kept here, on this phone only.").frame(height: 220) }
            }
        }
        .task(id: app.obd.isLive) {
            // Keeps the session under way up to date while this page is open.
            while !Task.isCancelled { if app.obd.isLive { app.obd.checkpoint() }; await app.records.refresh(); guard app.obd.isLive else { return }; try? await Task.sleep(for: .seconds(30)) }
        }
        .sheet(isPresented: $exporting) { ExportSheet(list: all.filter { picked.contains($0.id) }).environment(app).environment(\.palette, c) }
        .confirmationDialog("Delete \(picked.count) recording\(picked.count == 1 ? "" : "s")?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { app.records.delete(picked); if let v = app.viewing, picked.contains(v.id) { app.viewing = nil }; picked = [] }
        } message: { Text("The trips stay in Trips. Only the detailed sensor records are removed.") }
    }

    @ViewBuilder private var header: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if picking {
                    PillButton("Cancel") { picking = false; picked = [] }
                    Menu {
                        Button("Today") { pick(days: 1) }; Button("Last 7 days") { pick(days: 7) }; Button("Last 30 days") { pick(days: 30) }
                        Button("Everything") { picked = Set(all.map(\.id)) }; Button("Nothing") { picked = [] }
                    } label: { ButtonFace(title: "Pick days", symbol: "calendar") }
                    PillButton(picked.isEmpty ? "Export" : "Export \(picked.count)", "square.and.arrow.up", filled: true) { exporting = true }.disabled(picked.isEmpty).opacity(picked.isEmpty ? 0.45 : 1)
                    PillButton("Delete", "trash", tint: c.bad) { confirm = true }.disabled(picked.isEmpty).opacity(picked.isEmpty ? 0.45 : 1)
                } else {
                    PillButton("Export", "square.and.arrow.up", filled: true) { picking = true }.disabled(all.isEmpty).opacity(all.isEmpty ? 0.45 : 1)
                    Text(app.records.saving ? "Saving the last session" : "\(all.count) recorded · \(Int64(app.records.bytes).formatted(.byteCount(style: .file)))").font(.system(size: 14)).foregroundStyle(c.dim).padding(.leading, 6)
                }
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
    private func pick(days n: Int) {
        let from = Calendar.current.date(byAdding: .day, value: 1 - n, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        picked = Set(all.filter { $0.start >= from }.map(\.id))
    }

    private func mark(_ on: Bool) -> some View { Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 22, weight: .light)).foregroundStyle(on ? c.accent : c.dim) }

    @ViewBuilder private func dayRow(_ d: Date, _ list: [Recording]) -> some View {
        let ids = Set(list.map(\.id)), on = ids.isSubset(of: picked)
        let name = Calendar.current.isDateInToday(d) ? "Today" : d.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
        if picking {
            Button { if on { picked.subtract(ids) } else { picked.formUnion(ids) } } label: {
                HStack(spacing: 10) { mark(on); Text(name).font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink); Spacer(); Text("Whole day").font(.system(size: 14)).foregroundStyle(c.dim) }.padding(.horizontal, 13).frame(minHeight: 44)
            }.buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
        } else { Text(name).font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink).padding(.horizontal, 4).padding(.top, 6) }
    }

    private func row(_ r: Recording) -> some View {
        let on = picked.contains(r.id), now = r.id == app.records.now?.id
        return Button {
            if picking { if on { picked.remove(r.id) } else { picked.insert(r.id) } }
            else if now { app.viewing = nil; app.carTab = .health }
            else { app.viewing = r; app.carTab = r.partial ? .sensors : .health }
        } label: {
            HStack(spacing: 12) {
                if picking { mark(on) }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(r.start.formatted(date: .omitted, time: .shortened)) · \(r.title)").font(.system(size: 16, weight: .medium)).foregroundStyle(c.ink)
                    Text(detail(r, now)).font(.system(size: 14)).foregroundStyle(c.dim)
                }.lineLimit(1)
                Spacer(minLength: 4)
                if !r.seen.isEmpty { Text(r.seen.count == 1 ? r.seen[0] : "\(r.seen.count) codes").font(.system(size: 14, weight: .medium)).foregroundStyle(c.warn) }
                if let s = r.health?.score { Text("\(s)").font(.dial(19)).foregroundStyle(c.score(s)).accessibilityLabel("Health \(s)") }
                if !picking { Image(systemName: "chevron.right").foregroundStyle(c.dim) }
            }.padding(.horizontal, 13).padding(.vertical, 9).panel(14)
        }.buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func detail(_ r: Recording, _ now: Bool) -> String {
        var s = [now ? "Recording now" : Navigator.short(max(60, r.duration))]
        s.append(r.partial ? "Speed, revs and coolant only" : "\(r.stats.count + r.texts.count) readings")
        if r.car.demo { s.append("Demo") }
        return s.joined(separator: " · ")
    }
}

struct ExportSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.dismiss) private var dismiss
    let list: [Recording]
    @State private var options = RecordExport.Options()
    @State private var working = false
    @State private var problem: String?
    @State private var file: Ready?
    private struct Ready: Identifiable { let url: URL; var id: URL { url } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text("Export \(list.count) recording\(list.count == 1 ? "" : "s")").font(.system(size: 21, weight: .medium)); Spacer(); Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(c.dim).frame(width: 44, height: 44) }.accessibilityLabel("Close") }
                option("Report for a mechanic", "PDF with codes, health and sensor ranges", $options.report)
                option("Every sensor reading", "A spreadsheet file (CSV) for each session", $options.readings)
                option("Trouble codes", "Spreadsheet with meanings and likely causes", $options.codes)
                option("Trip summary", "Spreadsheet with one line for each session", $options.summary)
                option("Include where I drove", "Adds your location to the sensor readings", $options.location).disabled(!options.readings).opacity(options.readings ? 1 : 0.45)
            }.foregroundStyle(c.ink).padding(.horizontal, 20).padding(.top, 10)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                PillButton(working ? "Preparing" : "Create and share", working ? nil : "square.and.arrow.up", filled: true, action: make).disabled(working || options.isEmpty).opacity(working || options.isEmpty ? 0.45 : 1)
                if working { ProgressView().padding(.leading, 8) }
                if let problem { Text(problem).font(.system(size: 15)).foregroundStyle(c.bad).lineLimit(2).padding(.leading, 8) }
                Spacer(minLength: 0)
            }.padding(.horizontal, 20).padding(.vertical, 8).background(c.ground)
        }
        .background(c.ground)
        .presentationDetents([.large])
        .preferredColorScheme(c.night ? .dark : .light)
        .sheet(item: $file) { ShareFile(url: $0.url).ignoresSafeArea() }
    }
    private func option(_ t: String, _ d: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { VStack(alignment: .leading, spacing: 1) { Text(t).font(.system(size: 17)); Text(d).font(.system(size: 14)).foregroundStyle(c.dim) } }.tint(c.fill).frame(minHeight: 48)
    }
    private func make() {
        working = true; problem = nil
        Task {
            do { file = Ready(url: try await app.records.export(list, options)) } catch { problem = "That didn't work: \(error.localizedDescription)" }
            working = false
        }
    }
}

struct ShareFile: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}
