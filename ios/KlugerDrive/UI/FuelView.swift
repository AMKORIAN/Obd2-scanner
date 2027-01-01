import Charts
import MapKit
import PhotosUI
import SwiftUI
import VisionKit

enum FuelTab: String, CaseIterable { case prices = "Prices", spending = "Spending" }

/// A fill-up being checked before it's saved.
struct FillUp: Identifiable {
    let id = UUID()
    var purchase: FuelPurchase
    var isNew = true
    /// Nil when typed in; otherwise whether the receipt's figures agreed with each other.
    var checked: Bool?
    var hasDate = true
}

struct FuelView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.tall) private var tall
    @Environment(\.palette) private var c
    @State private var camera = false
    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    @State private var reading = false

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 9) {
            HStack(spacing: 8) {
                TabPills(items: FuelTab.allCases.map { ($0, $0.rawValue) }, selection: $app.fuelTab)
                if reading { ProgressView().padding(.trailing, 4) }
                PillButton(tall ? "Scan" : "Scan receipt", "doc.viewfinder", filled: true) { parked { if VNDocumentCameraViewController.isSupported { camera = true } else { picking = true } } }.disabled(reading)
                Menu {
                    Button("Choose a photo", systemImage: "photo") { parked { picking = true } }
                    Button("Type it in", systemImage: "keyboard") { parked { app.fillUp = FillUp(purchase: FuelPurchase(date: Date(), station: "", fuel: app.settings.fuelKind, litres: 0, total: 0)) } }
                } label: { Image(systemName: "plus").font(.system(size: 18, weight: .medium)).foregroundStyle(c.ink).frame(width: 46, height: 46).background(c.raised, in: .rect(cornerRadius: 10, style: .continuous)) }.accessibilityLabel("Other ways to add a fill-up")
            }
            Group { switch app.fuelTab { case .prices: FuelPrices(); case .spending: FuelSpending() } }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(10)
        .fullScreenCover(isPresented: $camera) { ReceiptCamera { image in camera = false; if let image { read(image) } }.ignoresSafeArea() }
        .photosPicker(isPresented: $picking, selection: $picked, matching: .images)
        .onChange(of: picked) { _, p in
            guard let p else { return }
            picked = nil
            Task {
                if let d = try? await p.loadTransferable(type: Data.self), let i = UIImage(data: d) { read(i) }
                else { app.obd.alert = CarAlert(title: "That photo couldn't be opened", detail: "", symbol: "photo", critical: false) }
            }
        }
        .sheet(item: $app.fillUp) { FillUpForm(fill: $0) }
    }

    /// Receipts are for when the car is standing still.
    private func parked(_ run: () -> Void) {
        if app.isMoving { app.obd.alert = CarAlert(title: "Park first", detail: "You can add the receipt once you've stopped.", symbol: "parkingsign", critical: false) } else { run() }
    }
    private func read(_ image: UIImage) {
        reading = true
        Task {
            defer { reading = false }
            let d = (try? await FuelService.read(image)) ?? ReceiptDraft()
            if d.litres == nil, d.total == nil { app.obd.alert = CarAlert(title: "Couldn't read that receipt", detail: "Try again flat and in good light, or type the figures in.", symbol: "doc.viewfinder", critical: false) }
            app.fillUp = FillUp(purchase: FuelPurchase(date: d.date ?? Date(), station: d.station ?? "", fuel: d.fuel ?? app.settings.fuelKind, litres: d.litres ?? 0, total: d.total ?? 0, scanned: true), checked: d.checked, hasDate: d.date != nil)
        }
    }
}

/// Apple's document scanner: it finds the receipt's edges and flattens it.
struct ReceiptCamera: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    func makeCoordinator() -> C { C(done) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController { let v = VNDocumentCameraViewController(); v.delegate = context.coordinator; return v }
    func updateUIViewController(_ v: VNDocumentCameraViewController, context: Context) {}
    final class C: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: (UIImage?) -> Void
        init(_ d: @escaping (UIImage?) -> Void) { done = d }
        func documentCameraViewController(_ v: VNDocumentCameraViewController, didFinishWith s: VNDocumentCameraScan) { done(s.pageCount > 0 ? s.imageOfPage(at: 0) : nil) }
        func documentCameraViewControllerDidCancel(_ v: VNDocumentCameraViewController) { done(nil) }
        func documentCameraViewController(_ v: VNDocumentCameraViewController, didFailWithError error: Error) { done(nil) }
    }
}

// MARK: - Checking a fill-up

struct FillUpForm: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let fill: FillUp
    @State private var date = Date()
    @State private var station = ""
    @State private var fuel = FuelKind.u91
    @State private var litres = ""
    @State private var total = ""
    @State private var full = true

    var body: some View {
        NavigationStack {
            Form {
                if let ok = fill.checked {
                    Section {
                        Label(ok ? "The litres, price and total add up. Have a quick look before saving." : "Some of this was hard to read. Please check it against the receipt.", systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(ok ? Color.green : .orange)
                        if !fill.hasDate { Label("No date was found, so today's is filled in.", systemImage: "calendar") }
                    }.font(.subheadline)
                }
                Section {
                    figure("Litres", $litres, "0.00"); figure("Total paid ($)", $total, "0.00")
                    LabeledContent("Price per litre", value: price.map { String(format: "$%.3f", $0) } ?? "–")
                } footer: {
                    if let p = price, !(0.8...3.6).contains(p) { Text("That price per litre looks wrong. Check the litres and total.").foregroundStyle(.orange) }
                    else if FuelLedger.isRepeat(made, in: app.fuel.purchases) { Text("This looks the same as a fill-up you've already saved.").foregroundStyle(.orange) }
                }
                Section {
                    Picker("Fuel", selection: $fuel) { ForEach(FuelKind.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
                    LabeledContent("Station") { TextField("Name", text: $station).multilineTextAlignment(.trailing) }
                    DatePicker("Date", selection: $date, in: ...Date().addingTimeInterval(86_400))
                    if fill.isNew { Toggle("I filled the tank right up", isOn: $full) }
                } footer: { if fill.isNew { Text("A full tank also resets the range shown in the app, if your car doesn't report its fuel level.") } }
                if !fill.isNew { Section { Button("Delete this fill-up", role: .destructive) { app.fuel.delete(fill.purchase); dismiss() } } }
            }
            .navigationTitle(fill.isNew ? "New fill-up" : "Fill-up").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(price == nil) }
            }
        }
        .onAppear {
            let p = fill.purchase
            date = p.date; station = p.station; fuel = p.fuel ?? app.settings.fuelKind
            litres = p.litres > 0 ? String(format: "%.2f", p.litres) : ""; total = p.total > 0 ? String(format: "%.2f", p.total) : ""
        }
    }
    private func figure(_ l: String, _ v: Binding<String>, _ hint: String) -> some View {
        LabeledContent(l) { TextField(hint, text: v).keyboardType(.decimalPad).multilineTextAlignment(.trailing).font(.body.weight(.semibold)).monospacedDigit() }
    }
    private func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil } }
    private var price: Double? { number(litres).flatMap { l in number(total).map { $0 / l } } }
    private var made: FuelPurchase {
        var p = fill.purchase
        p.date = date; p.station = station.trimmingCharacters(in: .whitespaces); p.fuel = fuel; p.litres = number(litres) ?? 0; p.total = number(total) ?? 0
        return p
    }
    private func save() {
        let p = made
        app.fuel.save(p)
        if fill.isNew {
            if full { app.settings.tankLitres = Kluger.tankLitres } else if let t = app.settings.tankLitres { app.settings.tankLitres = min(Kluger.tankLitres, t + p.litres) }
            app.settings.fuelKind = fuel
            withAnimation { app.fuelTab = .spending }
        }
        dismiss()
    }
}

// MARK: - Prices

struct FuelPrices: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    @State private var chosen: String?
    @State private var camera: MapCameraPosition = .automatic
    @State private var framed = false
    @State private var shown: MapCamera?
    /// Metres to a point on screen, to tell which labels would cover each other.
    @State private var scale = 45.0
    @State private var height = 0.0

    var body: some View {
        if app.fuel.hasKey {
            let layout = tall ? AnyLayout(VStackLayout(spacing: 9)) : AnyLayout(HStackLayout(spacing: 9))
            layout {
                if tall { map; list } else { list.frame(width: 322); map }
            }
            .task(id: app.settings.fuelKind) {
                // Checks once a minute; the service only asks FuelCheck again when it's worth it.
                while !Task.isCancelled { await app.fuel.refresh(app.location.location, app.settings.fuelKind); try? await Task.sleep(for: .seconds(app.location.location == nil ? 3 : 60)) }
            }
            .onChange(of: app.settings.fuelKind) { chosen = nil }
        } else { FuelCheckSetup() }
    }

    private var list: some View {
        @Bindable var s = app.settings
        let f = app.fuel
        return VStack(spacing: 8) {
            Picker("Fuel", selection: $s.fuelKind) { ForEach(FuelKind.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
            HStack {
                if let low = f.servos.first, let mean = f.average {
                    Text("From \(cents(low.price)) · average \(cents(mean))").lineLimit(1).minimumScaleFactor(0.8)
                } else { Text(f.loading ? "Getting prices" : "Within 7 km") }
                Spacer(minLength: 4)
                if f.loading { ProgressView().controlSize(.small).frame(width: 40, height: 30) }
                else { Button { Task { await f.refresh(app.location.location, s.fuelKind, force: true) } } label: { Image(systemName: "arrow.clockwise").frame(width: 40, height: 30) }.buttonStyle(Press()).accessibilityLabel("Refresh prices") }
            }.font(.system(size: 14)).foregroundStyle(c.dim).padding(.leading, 4)
            if let p = f.problem { Text(p).font(.system(size: 14)).foregroundStyle(c.warn).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4) }
            ScrollViewReader { r in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(f.servos) { v in row(v, v.id == f.servos.first?.id).id(v.id) }
                        if !f.servos.isEmpty { Text("Prices from NSW FuelCheck, in cents a litre").font(.system(size: 13)).foregroundStyle(c.dim).padding(6) }
                    }
                }.onChange(of: chosen) { _, id in if let id { withAnimation { r.scrollTo(id, anchor: .center) } } }
            }
        }.padding(10).panel()
    }

    private func row(_ v: Servo, _ best: Bool) -> some View {
        let on = chosen == v.id
        return VStack(alignment: .leading, spacing: 9) {
            Button { choose(on ? nil : v) } label: {
                HStack(spacing: 11) {
                    Text(cents(v.price)).font(.dial(21)).foregroundStyle(best ? c.good : c.ink).frame(width: 64, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(v.name).font(.system(size: 16, weight: .medium)).foregroundStyle(c.ink)
                        Text([best ? "Cheapest" : nil, Maneuver.distance(v.metres), v.updated.map { $0.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)) }].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(best ? c.good : c.dim)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }.frame(minHeight: 40)
            }.buttonStyle(Press())
            if on {
                Text(v.address).font(.system(size: 14)).foregroundStyle(c.dim)
                Button { go(v) } label: { ButtonFace(title: "Directions", symbol: "arrow.triangle.turn.up.right.diamond", filled: true, wide: true) }.buttonStyle(Press())
            }
        }.padding(.horizontal, 11).padding(.vertical, 7).background(on ? c.raised : c.raised.opacity(0.45), in: .rect(cornerRadius: 12, style: .continuous))
    }

    private var map: some View {
        let f = app.fuel, open = labelled(f.servos)
        return Map(position: $camera) {
            if let l = app.location.location {
                MapCircle(center: l.coordinate, radius: FuelService.radius).foregroundStyle(c.fill.opacity(0.06)).stroke(c.fill.opacity(0.5), lineWidth: 1.5)
                Annotation("", coordinate: l.coordinate) { CarPuck().scaleEffect(0.55) }
            }
            // Cheapest last, so it's drawn on top.
            ForEach(f.servos.reversed()) { v in
                Annotation("", coordinate: .init(latitude: v.latitude, longitude: v.longitude), anchor: open.contains(v.id) ? .bottom : .center) { if open.contains(v.id) { tag(v, v.id == f.servos.first?.id) } else { dot(v) } }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll)).mapControls {}
        .onMapCameraChange(frequency: .onEnd) { m in shown = m.camera; if height > 0 { scale = m.region.span.latitudeDelta * 111_320 / height } }
        .background { GeometryReader { g in Color.clear.onAppear { height = g.size.height }.onChange(of: g.size.height) { _, h in height = h } } }
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .topTrailing) {
            VStack(spacing: 0) { zoomButton("plus", "Zoom in", 0.5); zoomButton("minus", "Zoom out", 2) }.panel(16).shadow(color: .black.opacity(0.2), radius: 8, y: 3).padding(10)
        }
        .onAppear { frame() }.onChange(of: app.location.location) { if !framed { frame() } }
    }
    private func zoomButton(_ symbol: String, _ label: String, _ k: Double) -> some View {
        Button {
            guard let s = shown else { return }
            let next = MapCamera(centerCoordinate: s.centerCoordinate, distance: min(400_000, max(500, s.distance * k)), heading: s.heading, pitch: s.pitch)
            shown = next   // So quick taps add up instead of waiting for the map to settle.
            withAnimation(.easeInOut(duration: 0.3)) { camera = .camera(next) }
        } label: { Image(systemName: symbol).font(.system(size: 19, weight: .medium)).foregroundStyle(c.ink).frame(width: 50, height: 48).contentShape(.rect) }.buttonStyle(Press()).accessibilityLabel(label)
    }
    private func tag(_ v: Servo, _ best: Bool) -> some View {
        let on = chosen == v.id, fill = on ? c.fill : best ? Color(hex: 0x147A4B) : Color.white, ink = on || best ? Color.white : Color(hex: 0x171A20)
        return Button { choose(v) } label: {
            VStack(spacing: 0) {
                VStack(spacing: -1) {
                    if on || best { Text(v.brand).font(.system(size: 11, weight: .medium)).lineLimit(1) }
                    Text(cents(v.price)).font(.system(size: 15, weight: .bold)).monospacedDigit()
                }.fixedSize().foregroundStyle(ink).padding(.horizontal, 9).padding(.vertical, 5).background(fill, in: .rect(cornerRadius: 10, style: .continuous))
                Pointer().fill(fill).frame(width: 14, height: 7)
            }.shadow(color: .black.opacity(0.3), radius: 4, y: 2).scaleEffect(on ? 1.12 : 1, anchor: .bottom)
        }.buttonStyle(Press()).accessibilityLabel("\(v.name), \(cents(v.price)) cents")
    }

    /// Cheapest first, a price is shown wherever there's room. The rest are dots until the map is closer.
    private func labelled(_ all: [Servo]) -> Set<String> {
        var out: [Servo] = []
        for v in all.filter({ $0.id == chosen }) + all.filter({ $0.id != chosen }) {
            let clash = out.contains { o in
                abs(o.longitude - v.longitude) * 111_320 * cos(v.latitude * .pi / 180) < 62 * scale && abs(o.latitude - v.latitude) * 111_320 < 42 * scale
            }
            if !clash { out.append(v) }
        }
        return Set(out.map(\.id))
    }
    private func dot(_ v: Servo) -> some View {
        Button { choose(v) } label: { Circle().fill(.white).overlay { Circle().strokeBorder(Color(hex: 0x3E6AE1), lineWidth: 3) }.frame(width: 14, height: 14).shadow(color: .black.opacity(0.3), radius: 2, y: 1).frame(width: 32, height: 32) }
            .buttonStyle(Press()).accessibilityLabel("\(v.name), \(cents(v.price)) cents")
    }

    private func cents(_ v: Double) -> String { fmt(v, 1) }
    private func frame() {
        guard let l = app.location.location else { return }
        framed = true
        camera = .region(MKCoordinateRegion(center: l.coordinate, latitudinalMeters: FuelService.radius * 2.15, longitudinalMeters: FuelService.radius * 2.15))
    }
    private func choose(_ v: Servo?) {
        withAnimation(.spring(duration: 0.3)) { chosen = v?.id }
        guard let v else { return frame() }
        withAnimation(.easeInOut(duration: 0.5)) { camera = .region(MKCoordinateRegion(center: .init(latitude: v.latitude, longitude: v.longitude), latitudinalMeters: 3500, longitudinalMeters: 3500)) }
    }
    private func go(_ v: Servo) {
        app.open(.dashboard)
        Task { await app.nav.choose(Place(name: v.name, subtitle: v.address, latitude: v.latitude, longitude: v.longitude)) }
    }
}

private struct Pointer: Shape {
    func path(in r: CGRect) -> Path { Path { $0.move(to: .init(x: r.minX, y: r.minY)); $0.addLine(to: .init(x: r.maxX, y: r.minY)); $0.addLine(to: .init(x: r.midX, y: r.maxY)); $0.closeSubpath() } }
}

struct FuelCheckSetup: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.openURL) private var openURL
    @State private var key = ""
    @State private var secret = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                Text("Live petrol prices").font(.system(size: 24, weight: .medium)).foregroundStyle(c.ink)
                Text("Servos in NSW must report their prices to the government's FuelCheck. A free key lets this app read them. You only do this once.").foregroundStyle(c.dim)
                step(1, "Sign up on the API.NSW site and log in.")
                step(2, "Open the Fuel API there and subscribe to the Free plan.")
                step(3, "Copy the API key and API secret and paste them here. They stay on this iPhone.")
                VStack(spacing: 8) { field("API key", $key); field("API secret", $secret) }.padding(.leading, 34)
                HStack(spacing: 8) {
                    PillButton("Show prices", filled: true) { app.fuel.setKey(key, secret) }.disabled(!ready).opacity(ready ? 1 : 0.4)
                    PillButton("Open API.NSW", "safari") { openURL(URL(string: "https://api.nsw.gov.au/Product/Index/22")!) }
                }.padding(.leading, 34)
                if let p = app.fuel.problem { Text(p).foregroundStyle(c.bad).padding(.leading, 34) }
                PillButton("Find servos without prices", "fuelpump") { Task { await app.nearby("petrol station", "Petrol") } }.padding(.leading, 34)
            }.font(.system(size: 16)).padding(20).frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
        }.scrollDismissesKeyboard(.immediately).panel()
    }
    private var ready: Bool { [key, secret].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).count >= 8 } }
    private func field(_ t: String, _ v: Binding<String>) -> some View {
        TextField(t, text: v).autocorrectionDisabled().textInputAutocapitalization(.never).font(.system(size: 16, design: .monospaced)).padding(.horizontal, 13).frame(height: 46).background(c.raised, in: .rect(cornerRadius: 10, style: .continuous))
    }
    private func step(_ n: Int, _ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) { Text("\(n)").font(.dial(17)).foregroundStyle(c.dim).frame(width: 22); Text(t).foregroundStyle(c.ink) }
    }
}

// MARK: - Spending

struct FuelSpending: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var c
    @Environment(\.tall) private var tall
    @State private var chosen: Date?
    @State private var touched: Date?
    @State private var file: URL?

    var body: some View {
        let f = app.fuel
        if f.purchases.isEmpty {
            EmptyNote(symbol: "fuelpump", title: "No fill-ups yet", detail: "Scan a petrol receipt and it's added here, with a chart of what you spend each month. Your trips then show what they cost too.").panel()
        } else {
            let months = FuelLedger.months(f.purchases, count: 12), month = months.first { $0.start == chosen } ?? months.last
            let layout = tall ? AnyLayout(VStackLayout(spacing: 9)) : AnyLayout(HStackLayout(spacing: 9))
            layout {
                VStack(alignment: .leading, spacing: 10) {
                    if let month { summary(month, months) }
                    chart(months, month)
                }.padding(14).frame(maxHeight: tall ? 340 : .infinity).panel()
                fills(month).frame(width: tall ? nil : 290)
            }
            .onChange(of: touched) { _, d in if let d, let m = months.last(where: { $0.start <= d }) { chosen = m.start } }
            .task(id: f.purchases) { file = f.exportFile() }
        }
    }

    private func summary(_ m: FuelMonth, _ all: [FuelMonth]) -> some View {
        let before = all.firstIndex(of: m).flatMap { $0 > 0 ? all[$0 - 1] : nil }
        return HStack(alignment: .bottom, spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                Text(m.start.formatted(.dateTime.month(.wide).year())).font(.system(size: 14)).foregroundStyle(c.dim)
                Text(money(m.total)).font(.dial(38, .regular)).foregroundStyle(c.ink).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
            }.layoutPriority(1)
            Spacer(minLength: 0)
            stat("\(fmt(m.litres, 0)) L", "Litres")
            stat(m.price.map { String(format: "$%.3f", $0) } ?? "–", "Per litre")
            if let b = before, b.total > 0, m.total > 0 { stat("\(m.total >= b.total ? "+" : "−")\(money(abs(m.total - b.total), whole: true))", "vs \(b.start.formatted(.dateTime.month(.abbreviated)))") }
        }
    }
    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 0) { Text(v).font(.dial(17)).foregroundStyle(c.ink); Text(l).font(.system(size: 13)).foregroundStyle(c.dim) }.lineLimit(1).fixedSize()
    }

    private func chart(_ months: [FuelMonth], _ on: FuelMonth?) -> some View {
        Chart(months) { m in
            BarMark(x: .value("Month", m.start, unit: .month), y: .value("Spent", m.total), width: .fixed(20))
                .cornerRadius(4)
                .foregroundStyle(m.start == on?.start ? c.fill : c.fill.opacity(0.42))
                .accessibilityLabel(m.start.formatted(.dateTime.month(.wide).year())).accessibilityValue(money(m.total))
        }
        .chartXSelection(value: $touched)
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { v in
                AxisValueLabel(centered: true) { if let d = v.as(Date.self) { Text(d.formatted(.dateTime.month(.abbreviated)).prefix(3)).font(.system(size: 12)).foregroundStyle(d == on?.start ? c.ink : c.dim) } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine(stroke: .init(lineWidth: 1)).foregroundStyle(c.line)
                AxisValueLabel { if let d = v.as(Double.self) { Text("$\(Int(d))").font(.system(size: 12)).foregroundStyle(c.dim) } }
            }
        }
        .animation(.easeOut(duration: 0.3), value: months)
        .accessibilityLabel("Petrol spending by month")
    }

    private func fills(_ m: FuelMonth?) -> some View {
        let list = app.fuel.purchases.filter { p in m.map { Calendar.current.isDate(p.date, equalTo: $0.start, toGranularity: .month) } ?? true }
        return VStack(spacing: 6) {
            HStack {
                Text(list.count == 1 ? "1 fill-up" : "\(list.count) fill-ups").font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink)
                Spacer()
                if let file { ShareLink(item: file) { Image(systemName: "square.and.arrow.up").foregroundStyle(c.dim).frame(width: 44, height: 36) }.accessibilityLabel("Export every fill-up") }
            }.padding(.leading, 6)
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(list) { p in
                        Button { app.fillUp = FillUp(purchase: p, isNew: false) } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(p.station.isEmpty ? "Fill-up" : p.station).font(.system(size: 16, weight: .medium)).foregroundStyle(c.ink)
                                    Text("\(p.date.formatted(.dateTime.day().month(.abbreviated))) · \(fmt(p.litres, 1)) L · \(String(format: "$%.3f", p.price))").font(.system(size: 13)).foregroundStyle(c.dim)
                                }.lineLimit(1)
                                Spacer(minLength: 0)
                                Text(money(p.total)).font(.dial(17)).foregroundStyle(c.ink)
                            }.padding(.horizontal, 12).frame(minHeight: 52).background(c.raised.opacity(0.45), in: .rect(cornerRadius: 12, style: .continuous))
                        }.buttonStyle(Press())
                    }
                    if list.isEmpty { Text("Nothing this month").font(.system(size: 15)).foregroundStyle(c.dim).padding(20) }
                }
            }
        }.padding(9).panel()
    }
}

func money(_ v: Double, whole: Bool = false) -> String { "$" + v.formatted(.number.precision(.fractionLength(whole ? 0 : 2))) }
