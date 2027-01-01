import Foundation

/// Turns recordings into files that a mechanic, a spreadsheet or another app can open.
enum RecordExport {
    struct Options: Equatable {
        var report = true, readings = true, codes = true, summary = true
        /// Off to begin with: a drive usually starts or ends at home.
        var location = false
        var isEmpty: Bool { !report && !readings && !codes && !summary }
    }

    static func stamp(_ d: Date, _ format: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = format
        return f.string(from: d)
    }
    static func field(_ s: String) -> String { s.contains { ",\"\n\r".contains($0) } ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
    static func number(_ v: Double, _ dp: Int) -> String { String(format: "%.\(dp)f", v) }
    private static func table(_ rows: [[String]]) -> String { rows.map { $0.map(field).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n" }

    /// The unit in brackets, unless the name already ends with it.
    static func titled(_ name: String, _ unit: String) -> String { unit.isEmpty || name.hasSuffix("(\(unit))") ? name : "\(name) (\(unit))" }

    /// Every signal in the order the car lists them, ending with any the table doesn't know.
    static func signals(in keys: Set<String>) -> [(key: String, name: String, unit: String, decimals: Int, category: String)] {
        let known = PIDTable.definitions.values.sorted { $0.pid < $1.pid }.flatMap(\.signals).filter { keys.contains($0.key) }
        var used = Set<String>()
        var out: [(key: String, name: String, unit: String, decimals: Int, category: String)] = []
        for s in known where used.insert(s.key).inserted { out.append((s.key, s.name, s.unit, s.decimals, s.category)) }
        for k in keys.subtracting(used).sorted() { out.append((k, k, "", 2, "Other")) }
        return out
    }

    /// One row for each round of readings. A cell is empty when the car wasn't asked for that reading in that round.
    static func readings(_ lines: [RecordLine], location: Bool) -> String {
        let cols = signals(in: Set(lines.flatMap { Array(($0.n ?? [:]).keys) + Array(($0.s ?? [:]).keys) }))
        let start = lines.first?.t ?? 0
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        var out = [(["Time", "Seconds"] + cols.map { titled($0.name, $0.unit) } + (location ? ["Latitude", "Longitude"] : []) + ["Event"]).map(field).joined(separator: ",")]
        for l in lines where l.n?.isEmpty == false || l.s?.isEmpty == false || l.event != nil {
            var row = [f.string(from: Date(timeIntervalSince1970: l.t)), number(l.t - start, 1)]
            for c in cols { row.append(l.n?[c.key].map { number($0, max(1, c.decimals)) } ?? l.s?[c.key] ?? "") }
            if location { row += [l.la.map { number($0, 5) } ?? "", l.lo.map { number($0, 5) } ?? ""] }
            row.append(l.event ?? "")
            out.append(row.map(field).joined(separator: ","))
        }
        return out.joined(separator: "\r\n") + "\r\n"
    }

    static func summary(_ list: [Recording]) -> String {
        let cols = signals(in: Set(list.flatMap(\.stats.keys)))
        var rows = [["Start", "End", "Session", "Distance (km)", "Fuel used (L)", "L/100 km", "Engine running (min)", "Drive score", "Health score", "Codes seen", "Demo"]
                    + DriveQuality.Part.allCases.map { "\($0.rawValue) score" }
                    + cols.flatMap { c in ["lowest", "average", "highest"].map { "\(titled(c.name, c.unit)) \($0)" } }]
        for r in list {
            var row = [stamp(r.start, "yyyy-MM-dd HH:mm"), stamp(r.end, "yyyy-MM-dd HH:mm"), r.title, number(r.km, 1), r.trip.map { number($0.litres, 2) } ?? "", r.trip?.economy.map { number($0, 1) } ?? "", number(r.engineSeconds / 60, 1)]
            row += [r.km > 0.2 ? r.trip.map { "\($0.score)" } ?? "" : "", r.health.map { "\($0.score)" } ?? "", r.seen.joined(separator: " "), r.car.demo ? "yes" : ""]
            row += DriveQuality.Part.allCases.map { p in r.trip?.quality?.score(p).map { "\($0)" } ?? "" }
            for c in cols { if let s = r.stats[c.key] { row += [s.min, s.average, s.max].map { number($0, max(1, c.decimals)) } } else { row += ["", "", ""] } }
            rows.append(row)
        }
        return table(rows)
    }

    static func codes(_ list: [Recording]) -> String {
        var rows = [["Session", "Code", "Status at the end", "Meaning", "Severity", "Likely causes", "What to do"]]
        for r in list { for c in r.seen {
            let d = DTCDatabase.describe(c)
            rows.append([stamp(r.start, "yyyy-MM-dd HH:mm"), c, status(c, r.faults), d.title, d.severity.label, d.causes.joined(separator: "; "), d.fix])
        } }
        if rows.count == 1 { rows.append(["", "", "", "No trouble codes were seen in these sessions", "", "", ""]) }
        return table(rows)
    }
    static func status(_ c: String, _ f: FaultState) -> String {
        let s = [f.stored.contains(c) ? "stored" : nil, f.pending.contains(c) ? "pending" : nil, f.permanent.contains(c) ? "permanent" : nil].compactMap { $0 }
        return s.isEmpty ? "seen earlier, gone at the end" : s.joined(separator: ", ")
    }

    // MARK: The report

    private static func sentences(_ s: String...) -> String { s.filter { !$0.isEmpty }.map { ".!?".contains($0.last!) ? $0 : $0 + "." }.joined(separator: " ") }
    private static func safe(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }

    /// A readable report, turned into a PDF by the app.
    static func html(_ list: [Recording], made: Date = Date()) -> String {
        var h = """
        <html><head><meta charset="utf-8"><style>
        body{font:10pt -apple-system,Helvetica;color:#171a20} h1{font-size:20pt;font-weight:600;margin:0 0 2pt} h2{font-size:14pt;font-weight:600;margin:16pt 0 3pt} h3{font-size:11pt;font-weight:600;margin:9pt 0 3pt}
        p{margin:2pt 0} .dim{color:#5c5e62} table{width:100%;border-collapse:collapse} th,td{text-align:left;padding:3pt 5pt;border-bottom:0.5pt solid #d0d3d8;font-size:9pt;vertical-align:top} th{color:#5c5e62;font-weight:500} .n{text-align:right}
        </style></head><body>
        """
        h += "<h1>Kluger engine report</h1><p class=\"dim\">2006 Toyota Kluger V6 3.3 L. Made \(stamp(made, "d MMMM yyyy, h:mm a")).</p>"
        let vins = Set(list.filter { !$0.car.demo }.compactMap(\.car.vin)).sorted()
        if !vins.isEmpty { h += "<p>VIN \(safe(vins.joined(separator: ", ")))</p>" }
        if let a = list.map(\.start).min(), let b = list.map(\.start).max() {
            let from = stamp(a, "d MMMM yyyy"), to = stamp(b, "d MMMM yyyy")
            h += "<p>\(list.count) session\(list.count == 1 ? "" : "s"), \(from == to ? from : "\(from) to \(to)").</p>"
        }
        let codes = Array(Set(list.flatMap(\.seen))).sorted()
        h += "<h2>Trouble codes</h2>"
        if codes.isEmpty { h += list.contains { $0.faults.scannedAt != nil } ? "<p>None were found in these sessions.</p>" : "<p>Codes weren't read in these sessions.</p>" }
        else {
            h += "<table><tr><th>Code</th><th>Meaning</th><th>Severity</th><th>Seen in</th></tr>"
            for c in codes { let d = DTCDatabase.describe(c), n = list.filter { $0.seen.contains(c) }.count; h += "<tr><td>\(safe(c))</td><td>\(safe(d.title))</td><td>\(d.severity.label)</td><td>\(n) of \(list.count)</td></tr>" }
            h += "</table>"
        }
        for r in list { h += section(r) }
        return h + "<p class=\"dim\" style=\"margin-top:14pt\">Recorded by the Kluger Drive app through an OBD adapter. The health score is a guide, not a mechanic's inspection.</p></body></html>"
    }

    private static func section(_ r: Recording) -> String {
        var h = "<h2>\(stamp(r.start, "EEEE d MMMM yyyy, h:mm a"))\(r.car.demo ? " (demo car)" : "")</h2>"
        var facts = [r.title, r.duration < 60 ? "under a minute" : "\(Int((r.duration / 60).rounded())) min"]
        if r.km > 0.2, let e = r.trip?.economy { facts.append("\(number(e, 1)) L/100 km") }
        if let s = r.health { facts.append("health \(s.score) out of 100") }
        h += "<p>\(safe(facts.joined(separator: ", "))).</p>"
        if r.partial { h += "<p class=\"dim\">Recorded before the app kept every sensor, so only speed, revs and coolant are here.</p>" }
        if !r.seen.isEmpty { h += "<h3>Codes</h3>" + r.seen.map { c in "<p>\(safe(c)): \(safe(DTCDatabase.describe(c).title)) (\(status(c, r.faults)))</p>" }.joined() }
        if let m = r.faults.monitors {
            let open = m.monitors.filter { !$0.complete }.map(\.name)
            h += "<h3>Check-engine light and self-checks</h3><p>Light \(m.engineLight ? "on" : "off"). \(open.isEmpty ? "All self-checks complete." : "Not finished: \(safe(open.joined(separator: ", "))).")</p>"
        }
        if r.km > 0.2, let t = r.trip, let q = t.quality {
            h += "<h3>Driving: \(t.score) out of 100</h3><table>" + DriveQuality.Part.allCases.compactMap { p in q.score(p).map { "<tr><td>\(p.rawValue)</td><td class=\"n\">\($0)</td><td>\(safe(q.fact(p)))</td></tr>" } }.joined() + "</table>"
        }
        let f = (r.health?.findings ?? []).filter { $0.level != .ok }
        if !f.isEmpty { h += "<h3>What stood out</h3>" + f.map { "<p>\(safe($0.title)). <span class=\"dim\">\(safe(sentences($0.detail, $0.advice)))</span></p>" }.joined() }
        let cols = signals(in: Set(r.stats.keys))
        if !cols.isEmpty {
            h += "<h3>Sensors</h3><table><tr><th>Reading</th><th class=\"n\">Lowest</th><th class=\"n\">Average</th><th class=\"n\">Highest</th><th class=\"n\">Last</th><th>Unit</th></tr>"
            for c in cols { let s = r.stats[c.key]!; h += "<tr><td>\(safe(c.name))</td>" + [s.min, s.average, s.max, s.last].map { "<td class=\"n\">\(number($0, c.decimals))</td>" }.joined() + "<td>\(safe(c.unit))</td></tr>" }
            h += "</table>"
        }
        let t = signals(in: Set(r.texts.keys))
        if !t.isEmpty { h += "<h3>Status at the end</h3>" + t.map { "<p>\(safe($0.name)): \(safe(r.texts[$0.key] ?? ""))</p>" }.joined() }
        return h
    }

    /// Two sessions can start in the same minute, so names already used get a number.
    static func name(_ base: String, _ ext: String, used: inout Set<String>) -> String {
        var n = "\(base).\(ext)", i = 2
        while used.contains(n) { n = "\(base) (\(i)).\(ext)"; i += 1 }
        used.insert(n)
        return n
    }
}
