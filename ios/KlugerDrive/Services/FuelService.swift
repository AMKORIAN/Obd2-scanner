import CoreLocation
import SwiftUI
import Vision

/// Fill-ups, kept on this phone, and live petrol prices from NSW FuelCheck.
@MainActor @Observable final class FuelService {
    static let radius = 7000.0

    // MARK: Fill-ups

    private(set) var purchases: [FuelPurchase] = Store.load("fuel", []) { didSet { if !demo { Store.save("fuel", purchases) } } }
    /// Dollars a litre from the newest receipt.
    var lastPrice: Double? { FuelLedger.price(purchases, at: .distantFuture) }

    func save(_ p: FuelPurchase) {
        var all = purchases.filter { $0.id != p.id }
        all.append(p)
        purchases = all.sorted { $0.date > $1.date }
    }
    func delete(_ p: FuelPurchase) { purchases.removeAll { $0.id == p.id } }

    /// What a trip's petrol cost, at the price paid before it.
    func cost(litres: Double, at date: Date) -> Double? {
        guard litres > 0.005 else { return nil }
        return FuelLedger.price(purchases, at: date).map { $0 * litres }
    }

    func exportFile() -> URL? {
        let rows = purchases.map { p in
            [p.date.formatted(.iso8601.year().month().day().dateSeparator(.dash)), "\"\(p.station.replacingOccurrences(of: "\"", with: "'"))\"", p.fuel?.name ?? "", String(format: "%.2f", p.litres), String(format: "%.3f", p.price), String(format: "%.2f", p.total)].joined(separator: ",")
        }
        let u = FileManager.default.temporaryDirectory.appending(path: "Kluger fuel.csv")
        return (try? Data((["date,station,fuel,litres,price_per_litre,total"] + rows).joined(separator: "\n").utf8).write(to: u)).map { u }
    }

    // MARK: Prices nearby

    private(set) var servos: [Servo] = []
    private(set) var loading = false
    private(set) var problem: String?
    private(set) var fetched: Date?
    private(set) var hasKey = Keychain.read("fuelcheck") != nil
    @ObservationIgnored private var from: CLLocation?
    @ObservationIgnored private var kind: FuelKind?
    @ObservationIgnored private var token: (value: String, ends: Date)?
    @ObservationIgnored private var request = 0
    @ObservationIgnored private var demo = false

    var average: Double? { servos.isEmpty ? nil : servos.map(\.price).reduce(0, +) / Double(servos.count) }

    func setKey(_ key: String, _ secret: String) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines), s = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, !s.isEmpty else { return }
        guard Keychain.write("fuelcheck", "\(k):\(s)") else { problem = "This iPhone couldn't save the key. Restart the app and try again."; return }
        hasKey = true; token = nil; fetched = nil; problem = nil
    }
    func forgetKey() { Keychain.write("fuelcheck", nil); hasKey = false; token = nil; servos = []; fetched = nil; problem = nil }

    /// Prices change a few times a day and the free key has a monthly limit, so an answer is kept for ten minutes or two kilometres.
    func refresh(_ l: CLLocation?, _ fuel: FuelKind, force: Bool = false) async {
        if demo { showDemo(l); return }
        guard let secret = Keychain.read("fuelcheck") else { hasKey = false; return }
        guard let l else { problem = "Waiting for your location."; return }
        if !force, kind == fuel, let t = fetched, let from, Date().timeIntervalSince(t) < 600, from.distance(from: l) < 2000 { return }
        if kind != fuel { servos = [] }
        kind = fuel; request += 1
        let id = request
        loading = true; problem = nil
        defer { if id == request { loading = false } }
        do {
            let found = try await fetch(l, fuel, secret)
            guard id == request else { return }
            servos = found; fetched = Date(); from = l
            if found.isEmpty { problem = "FuelCheck has no \(fuel.name) prices within 7 km of here. It covers NSW only." }
        } catch {
            guard id == request, !Task.isCancelled else { return }
            problem = (error as? OBDError)?.message ?? "Couldn't get petrol prices. Check your mobile signal."
        }
    }

    private static let host = "https://api.onegov.nsw.gov.au"

    private func fetch(_ l: CLLocation, _ fuel: FuelKind, _ secret: String) async throws -> [Servo] {
        let bearer = try await signIn(secret)
        var r = URLRequest(url: URL(string: Self.host + "/FuelPriceCheck/v1/fuel/prices/nearby")!, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        r.setValue(String(secret.prefix { $0 != ":" }), forHTTPHeaderField: "apikey")
        r.setValue(UUID().uuidString, forHTTPHeaderField: "transactionid")
        r.setValue(FuelCheck.formatter("dd/MM/yyyy hh:mm:ss a", zone: TimeZone(identifier: "UTC")).string(from: Date()), forHTTPHeaderField: "requesttimestamp")
        let c = l.coordinate
        let body: [String: Any] = ["fueltype": fuel.rawValue, "brand": [String](), "namedlocation": "", "latitude": String(format: "%.3f", c.latitude), "longitude": String(format: "%.3f", c.longitude),
                                   "radius": "7", "sortby": "price", "sortascending": "true"]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, reply) = try await URLSession.shared.data(for: r)
        let code = (reply as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { token = nil }
        try Self.check(code)
        return try FuelCheck.servos(data, latitude: c.latitude, longitude: c.longitude, within: Self.radius, fuel: fuel)
    }

    private func signIn(_ secret: String) async throws -> String {
        if let t = token, t.ends > Date() { return t.value }
        var r = URLRequest(url: URL(string: Self.host + "/oauth/client_credential/accesstoken?grant_type=client_credentials")!, timeoutInterval: 20)
        r.setValue("Basic \(Data(secret.utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")
        let (data, reply) = try await URLSession.shared.data(for: r)
        try Self.check((reply as? HTTPURLResponse)?.statusCode ?? 0)
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let t = o["access_token"] as? String else { throw OBDError("FuelCheck didn't accept the key. Check the API key and secret.") }
        let life = (o["expires_in"] as? String).flatMap(Double.init) ?? (o["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        token = (t, Date().addingTimeInterval(max(60, life - 120)))
        return t
    }
    private static func check(_ code: Int) throws {
        switch code {
        case 200..<300: return
        case 400, 401, 403: throw OBDError("FuelCheck didn't accept the key. Check the API key and secret, and that you're subscribed to the Fuel API.")
        case 429: throw OBDError("The FuelCheck key has reached its limit for now. Try again later.")
        default: throw OBDError("FuelCheck isn't answering right now (\(code)). Try again in a few minutes.")
        }
    }

    // MARK: Receipts

    /// Reads a photo of a receipt on this phone. Nothing is sent anywhere.
    nonisolated static func read(_ image: UIImage) async throws -> ReceiptDraft {
        guard let cg = image.cgImage else { throw OBDError("That picture couldn't be opened.") }
        let turn = CGImagePropertyOrientation(image.imageOrientation)
        return try await Task.detached(priority: .userInitiated) {
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = .accurate; r.usesLanguageCorrection = false; r.recognitionLanguages = ["en-US"]
            try VNImageRequestHandler(cgImage: cg, orientation: turn).perform([r])
            let pieces = (r.results ?? []).compactMap { o -> (text: String, x: Double, y: Double, height: Double)? in
                guard let t = o.topCandidates(1).first?.string else { return nil }
                let b = o.boundingBox
                return (text: t, x: Double(b.minX), y: Double(1 - b.midY), height: Double(b.height))
            }
            return ReceiptParser.parse(ReceiptParser.rows(pieces))
        }.value
    }

    // MARK: Demo

    #if DEBUG
    /// Made-up prices and fill-ups for the automated screenshots. Never saved.
    func useDemo() {
        demo = true; hasKey = true
        let cal = Calendar.current, now = Date()
        let made: [(Int, Double, Double, String)] = [(4, 58.2, 1.819, "BP Artarmon"), (17, 61.4, 1.899, "Ampol"), (33, 55.1, 1.959, "7-Eleven"), (46, 60.8, 1.789, "Costco"), (61, 57.7, 2.039, "Shell"), (75, 44.0, 1.859, "Metro"), (96, 62.3, 1.779, "BP Artarmon"),
                                                    (110, 58.9, 1.929, "United"), (128, 60.2, 1.999, "Ampol"), (141, 51.6, 1.839, "7-Eleven"), (160, 59.4, 1.749, "Costco")]
        purchases = made.map { d, l, p, s in FuelPurchase(date: cal.date(byAdding: .day, value: -d, to: now) ?? now, station: s, fuel: .u91, litres: l, total: (l * p * 100).rounded() / 100, scanned: true) }
    }
    #endif
    private func showDemo(_ l: CLLocation?) {
        guard let c = l?.coordinate else { return }
        let made: [(String, String, Double, Double, Double)] = [("Metro", "12 Harbour St", 0.012, 0.006, 175.9), ("7-Eleven", "88 Regent St", -0.018, 0.004, 179.9), ("Ampol", "240 William St", 0.003, 0.017, 189.9), ("BP", "5 Parramatta Rd", -0.012, -0.022, 192.9),
                                                                ("Shell", "61 Victoria Rd", 0.016, -0.026, 199.9), ("United", "17 Anzac Pde", -0.031, 0.018, 183.5), ("BP", "301 Military Rd", 0.044, 0.024, 209.9)]
        servos = made.enumerated().map { i, m in
            Servo(id: "\(i)", brand: m.0, name: "\(m.0) \(m.1.split(separator: " ")[1])", address: m.1, latitude: c.latitude + m.2, longitude: c.longitude + m.3, price: m.4, updated: Date().addingTimeInterval(-Double(i + 1) * 2900), metres: FuelCheck.distance(c.latitude, c.longitude, c.latitude + m.2, c.longitude + m.3))
        }.sorted { $0.price < $1.price }
        fetched = Date()
    }
}

extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o { case .up: self = .up; case .down: self = .down; case .left: self = .left; case .right: self = .right; case .upMirrored: self = .upMirrored; case .downMirrored: self = .downMirrored; case .leftMirrored: self = .leftMirrored; case .rightMirrored: self = .rightMirrored; @unknown default: self = .up }
    }
}
