import Foundation

enum FuelKind: String, Codable, CaseIterable, Identifiable {
    case e10 = "E10", u91 = "U91", p95 = "P95", p98 = "P98"
    var id: String { rawValue }
    var name: String { switch self { case .e10: "E10"; case .u91: "91"; case .p95: "95"; case .p98: "98" } }
}

/// One fill-up.
struct FuelPurchase: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date, station: String, fuel: FuelKind?
    var litres: Double, total: Double
    var scanned = false
    /// Dollars a litre, after any discount.
    var price: Double { litres > 0 ? total / litres : 0 }
}

struct FuelMonth: Identifiable, Hashable {
    let start: Date
    var total = 0.0, litres = 0.0, count = 0
    var id: Date { start }
    var price: Double? { litres > 0 ? total / litres : nil }
}

enum FuelLedger {
    /// The last `count` months, oldest first, with empty months kept so the chart has no gaps.
    static func months(_ all: [FuelPurchase], count: Int, now: Date = Date(), calendar: Calendar = .current) -> [FuelMonth] {
        guard let this = calendar.dateInterval(of: .month, for: now)?.start else { return [] }
        var out = (0..<count).reversed().compactMap { calendar.date(byAdding: .month, value: -$0, to: this).map { FuelMonth(start: $0) } }
        for p in all {
            guard let s = calendar.dateInterval(of: .month, for: p.date)?.start, let i = out.firstIndex(where: { $0.start == s }) else { continue }
            out[i].total += p.total; out[i].litres += p.litres; out[i].count += 1
        }
        return out
    }
    /// What a litre in the tank cost at that time: the last fill-up before it, or the first one after if there was none.
    static func price(_ all: [FuelPurchase], at date: Date) -> Double? {
        let ok = all.filter { $0.litres > 0 && $0.total > 0 }
        return (ok.filter { $0.date <= date }.max { $0.date < $1.date } ?? ok.min { $0.date < $1.date })?.price
    }
    static func isRepeat(_ p: FuelPurchase, in all: [FuelPurchase]) -> Bool {
        all.contains { $0.id != p.id && abs($0.total - p.total) < 0.005 && abs($0.litres - p.litres) < 0.02 && abs($0.date.timeIntervalSince(p.date)) < 86_400 }
    }
}

// MARK: - Live prices

struct Servo: Identifiable, Hashable {
    let id: String, brand: String, name: String, address: String
    let latitude: Double, longitude: Double
    /// Cents a litre.
    let price: Double
    let updated: Date?
    var metres = 0.0
}

/// Reads the NSW Government's FuelCheck answers. Numbers sometimes arrive as text, so nothing is assumed.
enum FuelCheck {
    static func servos(_ data: Data, latitude: Double, longitude: Double, within metres: Double, fuel: FuelKind) throws -> [Servo] {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any], let stations = o["stations"] as? [[String: Any]], let prices = o["prices"] as? [[String: Any]] else { throw OBDError("FuelCheck sent an answer this app can't read.") }
        var byCode: [String: (price: Double, updated: Date?)] = [:]
        for p in prices {
            guard let c = text(p["stationcode"]), let v = number(p["price"]), v > 50, v < 500 else { continue }
            if let f = text(p["fueltype"]), f.uppercased() != fuel.rawValue { continue }
            byCode[c] = (v, text(p["lastupdated"]).flatMap(date))
        }
        return stations.compactMap { s -> Servo? in
            guard let c = text(s["code"]), let p = byCode[c], let l = s["location"] as? [String: Any], let la = number(l["latitude"]), let lo = number(l["longitude"]) else { return nil }
            let d = distance(latitude, longitude, la, lo)
            guard d <= metres else { return nil }
            return Servo(id: c, brand: text(s["brand"]) ?? "", name: text(s["name"]) ?? "Service station", address: text(s["address"]) ?? "", latitude: la, longitude: lo, price: p.price, updated: p.updated, metres: d)
        }.sorted { ($0.price, $0.metres) < ($1.price, $1.metres) }
    }
    static func distance(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        let k = cos((a + c) / 2 * .pi / 180)
        return hypot((c - a) * 111_320, (d - b) * 111_320 * k)
    }
    private static func text(_ v: Any?) -> String? {
        if let s = v as? String { return s.isEmpty ? nil : s }
        return (v as? NSNumber)?.stringValue
    }
    private static func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) }
    static func date(_ s: String) -> Date? {
        for f in ["dd/MM/yyyy HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "dd/MM/yyyy hh:mm:ss a", "yyyy-MM-dd'T'HH:mm:ss"] { if let d = formatter(f).date(from: s) { return d } }
        return nil
    }
    static func formatter(_ f: String, zone: TimeZone? = TimeZone(identifier: "Australia/Sydney")) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX"); d.timeZone = zone; d.dateFormat = f; d.isLenient = false
        return d
    }
}

// MARK: - Receipts

/// What could be read from a petrol receipt. Anything unsure is left empty for the driver to fill in.
struct ReceiptDraft: Equatable {
    var date: Date?, station: String?, fuel: FuelKind?, litres: Double?, total: Double?
    /// Litres times price came to the amount printed, so the figures back each other up.
    var checked = false
}

enum ReceiptParser {
    private struct Figure { let value: Double, decimals: Int, row: Int, after: String, before: String }

    static func parse(_ rows: [String], now: Date = Date(), zone: TimeZone = .current) -> ReceiptDraft {
        var out = ReceiptDraft()
        let upper = rows.map { $0.uppercased() }
        let figures = upper.enumerated().flatMap { i, r in Self.figures(r, i) }
        out.date = date(upper, now: now, zone: zone)
        out.station = station(rows)
        out.fuel = fuel(upper)

        // Dollars a litre, printed either as 1.899 or as 189.9 cents.
        let prices: [(value: Double, row: Int, sure: Bool)] = figures.compactMap { f in
            let marked = isPerLitre(f)
            if f.value >= 0.8, f.value <= 3.6, f.decimals == 3 || marked { return (f.value, f.row, marked) }
            if f.value >= 80, f.value <= 360, f.decimals == 1 || marked { return (f.value / 100, f.row, marked) }
            return nil
        }
        let volumes = figures.filter { $0.value >= 1.5 && $0.value <= 150 && $0.decimals >= 2 }
        let amounts = figures.filter { $0.decimals == 2 && $0.value >= 2 && $0.value <= 600 }
        func isLitres(_ f: Figure) -> Bool {
            f.after.range(of: #"^\s*L(TRS?|ITRES?|ITERS?)?\b(?!\s*/)"#, options: .regularExpression) != nil || f.before.range(of: #"(LITRES?|LITERS?|LTRS?|VOLUME|QTY|QUANTITY)[ :]*$"#, options: .regularExpression) != nil
        }

        // The three figures that multiply out are the fill-up, wherever they sit on the page.
        var best: (score: Double, l: Double, p: Double, a: Double)?
        for v in volumes { for p in prices { for a in amounts where a.value != v.value || a.row != v.row {
            let off = abs(v.value * p.value - a.value)
            guard off <= 0.02 + v.value * 0.0006 else { continue }
            var score = -Double(abs(v.row - p.row) + abs(a.row - v.row)) * 0.2 - off * 20
            if isLitres(v) { score += 6 }
            if p.sure { score += 4 }
            if v.decimals == 3 { score += 1 }
            if score > best?.score ?? -.infinity { best = (score, v.value, p.value, a.value) }
        } } }

        let paid = total(upper, figures)
        if let b = best {
            out.litres = b.l; out.checked = true
            // A smaller total is a discount. A bigger one means something else was bought too.
            let words = ["DISC", "SAV", "DOCKET", "OFFER", "REWARD"]
            let discounted = upper.contains { r in words.contains(where: r.contains) }
            if let paid, discounted, paid < b.a - 0.005, paid > b.a * 0.7 { out.total = paid } else { out.total = b.a }
            return out
        }
        let volume = volumes.first(where: isLitres)?.value, price = (prices.first(where: \.sure) ?? prices.first)?.value
        if let volume { out.litres = volume; out.total = paid ?? price.map { ($0 * volume * 100).rounded() / 100 } }
        else if let paid { out.total = paid; out.litres = price.map { (paid / $0 * 100).rounded() / 100 } }
        if let l = out.litres, let t = out.total, !(0.8...3.6).contains(t / l) { out.litres = volume; if volume != nil { out.total = nil } }
        return out
    }

    private static func isPerLitre(_ f: Figure) -> Bool {
        if f.before.hasSuffix("@") || f.before.hasSuffix("@ $") || f.before.hasSuffix("@$") || f.after.hasPrefix("CPL") { return true }
        if f.after.range(of: #"^\s*(\$|C|¢|CENTS?)?\s*(/|P\s?ER)\s*L"#, options: .regularExpression) != nil { return true }
        return f.before.range(of: #"(PRICE ?(/|PER) ?L(IT(RE|ER))?|\$ ?/ ?L(TR)?|UNIT PRICE|CPL)[ :$]*$"#, options: .regularExpression) != nil
    }

    /// Letters that printers and cameras confuse with digits are put right, but only inside a number.
    private static func figures(_ row: String, _ i: Int) -> [Figure] {
        guard let re = try? NSRegularExpression(pattern: #"(?<![0-9A-Z.,/:-])([0-9OIL]{1,4}) ?[.,] ?([0-9OIL]{1,3})(?![0-9.,:]|/(?!\s*L))"#) else { return [] }
        let ns = row as NSString
        return re.matches(in: row, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            func fix(_ n: Int) -> String { ns.substring(with: m.range(at: n)).replacingOccurrences(of: "O", with: "0").replacingOccurrences(of: "I", with: "1") }
            var a = fix(1), b = fix(2)
            // "45.12L" is litres, not 45.121.
            var end = m.range.location + m.range.length
            while b.hasSuffix("L") { b.removeLast(); end -= 1 }
            a = a.replacingOccurrences(of: "L", with: "1"); b = b.replacingOccurrences(of: "L", with: "1")
            guard !b.isEmpty, ns.substring(with: m.range).contains(where: \.isNumber), let v = Double("\(a).\(b)") else { return nil }
            return Figure(value: v, decimals: b.count, row: i, after: ns.substring(from: end), before: ns.substring(to: m.range.location).trimmingCharacters(in: .whitespaces))
        }
    }

    private static func total(_ rows: [String], _ figures: [Figure]) -> Double? {
        func find(_ words: [String]) -> Double? {
            for (i, r) in rows.enumerated().reversed() where words.contains(where: r.contains) && !["SUB", "GST", "TAX", "SAV", "DISC", "LITRE", "POINT", "ITEM"].contains(where: r.contains) {
                if let f = figures.last(where: { $0.row == i && $0.decimals == 2 }) { return f.value }
                // The amount is often read as a line of its own just below.
                if i + 1 < rows.count, rows[i + 1].filter(\.isLetter).count < 4, let f = figures.first(where: { $0.row == i + 1 && $0.decimals == 2 }) { return f.value }
            }
            return nil
        }
        return find(["TOTAL"]) ?? find(["AMOUNT", "EFTPOS", "VISA", "MASTERCARD", "PURCHASE", "PAID"])
    }

    private static func fuel(_ rows: [String]) -> FuelKind? {
        func has(_ p: String) -> Bool { rows.contains { $0.range(of: p, options: .regularExpression) != nil } }
        if has(#"\bE[1I][0O]\b"#) { return .e10 }
        if has(#"(?<![.,/:$-])\b(P?ULP ?)?98\b(?![.,/:-])|V-?POWER(?! DIESEL)|ULTIMATE(?! DIESEL)|SUPREME ?\+"#) { return .p98 }
        if has(#"(?<![.,/:$-])\b(P?ULP ?)?95\b(?![.,/:-])|PREMIUM UNL"#) { return .p95 }
        if has(#"(?<![.,/:$-])\b(ULP ?|U)?91\b(?![.,/:-])|\bULP\b|UNLEADED"#) { return .u91 }
        return nil
    }

    private static let brands = [("7-ELEVEN", "7-Eleven"), ("7 ELEVEN", "7-Eleven"), ("7ELEVEN", "7-Eleven"), ("COSTCO", "Costco"), ("AMPOL", "Ampol"), ("CALTEX", "Caltex"), ("REDDY EXPRESS", "Reddy Express"), ("COLES EXPRESS", "Coles Express"),
                                 ("SHELL", "Shell"), ("METRO", "Metro"), ("UNITED", "United"), ("LIBERTY", "Liberty"), ("SPEEDWAY", "Speedway"), ("MOBIL", "Mobil"), ("PUMA", "Puma"), ("BUDGET", "Budget"), ("EG AUSTRALIA", "EG Ampol"), ("EG FUEL", "EG Ampol")]
    private static func station(_ rows: [String]) -> String? {
        for r in rows.prefix(14) {
            let u = r.uppercased()
            guard let b = brands.first(where: { u.contains($0.0) })?.1 ?? (u.range(of: #"\bBP\b"#, options: .regularExpression) != nil ? "BP" : nil) else { continue }
            // "BP Artarmon" says more than "BP", as long as the rest is just a name.
            let name = r.trimmingCharacters(in: .whitespaces)
            let plain = name.count <= 30 && !name.contains(where: \.isNumber) && !u.contains("PTY") && !u.contains("WELCOME") && !u.contains("WWW") && !u.contains("THANK")
            return plain && name.count > b.count + 2 ? tidy(name) : b
        }
        return rows.prefix(4).first { $0.filter(\.isLetter).count >= 5 && !$0.contains(where: \.isNumber) && !["TAX INVOICE", "RECEIPT", "WELCOME"].contains(where: $0.uppercased().contains) }.map { tidy($0.trimmingCharacters(in: .whitespaces)) }
    }
    private static func tidy(_ s: String) -> String { s.split(separator: " ").map { $0.count <= 2 && $0 == $0.uppercased() ? String($0) : $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined(separator: " ") }

    private static func date(_ rows: [String], now: Date, zone: TimeZone) -> Date? {
        let shapes: [(String, [String])] = [
            (#"\b\d{1,2}/\d{1,2}/\d{4}\b"#, ["d/M/yyyy"]), (#"\b\d{4}-\d{2}-\d{2}\b"#, ["yyyy-MM-dd"]), (#"\b\d{1,2}/\d{1,2}/\d{2}\b"#, ["d/M/yy"]),
            (#"\b\d{1,2}[-.]\d{1,2}[-.]\d{4}\b"#, ["d-M-yyyy"]), (#"\b\d{1,2}[-.]\d{1,2}[-.]\d{2}\b"#, ["d-M-yy"]),
            (#"\b\d{1,2}[ -]?(JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*[ -,]*\d{4}\b"#, ["d MMM yyyy"]), (#"\b\d{1,2}[ -]?(JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*[ -]?\d{2}\b"#, ["d MMM yy"])]
        for (pattern, formats) in shapes {
            for (i, r) in rows.enumerated() {
                guard let m = r.range(of: pattern, options: .regularExpression) else { continue }
                var s = String(r[m])
                if formats[0].contains("MMM"), let w = s.range(of: "[A-Z]+", options: .regularExpression) {
                    let digits = s.split { !$0.isNumber }
                    guard digits.count == 2 else { continue }
                    s = "\(digits[0]) \(s[w].prefix(3).capitalized) \(digits[1])"
                } else if formats[0].contains("-") { s = s.replacingOccurrences(of: ".", with: "-") }
                guard let day = FuelCheck.formatter(formats[0], zone: zone).date(from: s), day < now.addingTimeInterval(86_400), day > now.addingTimeInterval(-3 * 365 * 86_400) else { continue }
                let clock = ([r] + rows[max(0, i - 1)...min(rows.count - 1, i + 1)]).lazy.compactMap(time).first
                var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
                return cal.date(bySettingHour: clock?.0 ?? 12, minute: clock?.1 ?? 0, second: 0, of: day)
            }
        }
        return nil
    }
    private static func time(_ r: String) -> (Int, Int)? {
        guard let m = r.range(of: #"\b\d{1,2}:\d{2}(:\d{2})?\s?(AM|PM)?"#, options: .regularExpression) else { return nil }
        let s = r[m], n = s.split { !$0.isNumber }.compactMap { Int($0) }
        guard n.count >= 2, n[1] < 60 else { return nil }
        let h = s.hasSuffix("PM") ? n[0] % 12 + 12 : s.hasSuffix("AM") ? n[0] % 12 : n[0]
        return h < 24 ? (h, n[1]) : nil
    }

    /// Puts pieces of text back into rows. Columns on a receipt are often read as separate pieces.
    static func rows(_ pieces: [(text: String, x: Double, y: Double, height: Double)]) -> [String] {
        var lines: [[(text: String, x: Double, y: Double, height: Double)]] = []
        for p in pieces.sorted(by: { $0.y < $1.y }) {
            if let l = lines.last, let f = l.last, abs(f.y - p.y) < max(f.height, p.height) * 0.55 { lines[lines.count - 1].append(p) } else { lines.append([p]) }
        }
        return lines.map { $0.sorted { $0.x < $1.x }.map(\.text).joined(separator: " ") }
    }
}
