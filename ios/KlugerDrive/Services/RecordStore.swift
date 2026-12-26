import CoreLocation
import SwiftUI

extension Recording {
    /// A trip from before full recording, as the few readings it kept.
    static func lines(from t: Trip) -> [RecordLine] {
        var first = RecordLine(t.summary.start.timeIntervalSince1970)
        first.car = CarDetails(demo: t.demo, partial: true)
        var out = [first] + t.samples.map { s in
            var l = RecordLine(s.t); l.n = ["speed": s.speed, "rpm": s.rpm]; if let c = s.coolant { l.n?["coolant"] = c }
            l.la = s.lat; l.lo = s.lon
            return l
        }
        out += t.events.map { var l = RecordLine($0.t); l.event = $0.type.label; return l }
        out.sort { $0.t < $1.t }
        var last = RecordLine(max(out.last?.t ?? 0, t.summary.end.timeIntervalSince1970)); last.sum = t.summary
        if let h = t.health {
            last.health = HealthReport(score: h.score, scores: h.systems, findings: [], confidence: h.confidence)
            if h.stored != nil || h.pending != nil { last.codes = FaultState(stored: h.stored ?? [], pending: h.pending ?? [], scannedAt: t.summary.end) }
        }
        return out + [last]
    }
}

/// Keeps everything the car says, from connecting to switching off, whether or not it's driven.
/// Each session has a log that grows as it goes, and a short index made from it afterwards. All of it stays on this phone.
@MainActor @Observable final class RecordStore {
    /// Finished sessions, newest first.
    private(set) var list: [Recording] = []
    /// The session under way, as it was when last looked at.
    private(set) var now: Recording?
    /// True while a session that has just ended is being put away.
    private(set) var saving = false
    @ObservationIgnored var location: (() -> CLLocation?)?
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var current: UUID?
    @ObservationIgnored private var waiting: [RecordLine] = []
    @ObservationIgnored private var handle: FileHandle?
    @ObservationIgnored private var lastFlush = Date.distantPast
    @ObservationIgnored private var newest = 0.0

    init(folder: URL = .applicationSupportDirectory.appending(path: "Recordings")) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private nonisolated static func log(_ f: URL, _ id: UUID) -> URL { f.appending(path: "\(id.uuidString).klog") }
    private nonisolated static func card(_ f: URL, _ id: UUID) -> URL { f.appending(path: "\(id.uuidString).json") }
    private nonisolated static let kind: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    // MARK: Opening

    /// Reads the list, finishes anything a crash left behind, and once, brings in trips from before full recording.
    func load(older trips: [Trip] = []) async {
        let f = folder, busy = current
        let found = await Task.detached(priority: .utility) { () -> [Recording] in
            for t in trips where !FileManager.default.fileExists(atPath: Self.log(f, t.id).path) { try? RecordLog.encode(Recording.lines(from: t)).write(to: Self.log(f, t.id), options: Self.kind) }
            let files = (try? FileManager.default.contentsOfDirectory(at: f, includingPropertiesForKeys: nil)) ?? []
            return files.filter { $0.pathExtension == "klog" }.compactMap { u in
                guard let id = UUID(uuidString: u.deletingPathExtension().lastPathComponent), id != busy else { return nil }
                if let d = try? Data(contentsOf: Self.card(f, id)), let r = try? JSONDecoder().decode(Recording.self, from: d) { return r }
                return Self.putAway(f, id)
            }
        }.value
        let have = Set(list.map(\.id))
        list = (list + found.filter { !have.contains($0.id) && $0.id != current }).sorted { $0.start > $1.start }
    }

    /// Makes the index for a finished log. A log with nothing useful in it is removed.
    private nonisolated static func putAway(_ f: URL, _ id: UUID) -> Recording? {
        guard let d = try? Data(contentsOf: log(f, id)) else { return nil }
        guard let r = Recording.index(RecordLog.decode(d), id: id, bytes: d.count) else { try? FileManager.default.removeItem(at: log(f, id)); return nil }
        if let c = try? JSONEncoder().encode(r) { try? c.write(to: card(f, id), options: kind) }
        return r
    }

    // MARK: Recording

    /// Shares its id with the trip, if the session turns into one.
    func begin(_ id: UUID, car: CarDetails) {
        current = id; now = nil; waiting = []; newest = 0
        var l = RecordLine(Date().timeIntervalSince1970); l.car = car
        waiting.append(l)
    }

    private func add(_ change: (inout RecordLine) -> Void) {
        guard current != nil else { return }
        // The clock can be corrected backwards, but a log only goes forwards.
        newest = max(newest, Date().timeIntervalSince1970)
        var l = RecordLine((newest * 1000).rounded() / 1000)
        change(&l)
        waiting.append(l)
        if Date().timeIntervalSince(lastFlush) > 5 { flush() }
    }

    /// `r` holds only what was read in this round.
    func add(_ r: Readings) {
        guard !r.numbers.isEmpty || !r.texts.isEmpty else { return }
        let l = location?().flatMap { -$0.timestamp.timeIntervalSinceNow < 10 ? $0.coordinate : nil }
        add {
            $0.n = r.numbers.isEmpty ? nil : r.numbers.mapValues { ($0 * 1000).rounded() / 1000 }
            $0.s = r.texts.isEmpty ? nil : r.texts
            $0.la = l.map { ($0.latitude * 1e5).rounded() / 1e5 }; $0.lo = l.map { ($0.longitude * 1e5).rounded() / 1e5 }
        }
    }
    func add(_ f: FaultState) { add { $0.codes = f } }
    func add(event: String) { add { $0.event = event } }
    /// How things stand, so even a session that's cut off has its score and distance.
    func add(trip: TripSummary, health: HealthReport?) { add { $0.sum = trip; $0.health = health }; flush() }

    private func flush() {
        lastFlush = Date()
        guard let id = current, !waiting.isEmpty else { return }
        let u = Self.log(folder, id)
        if handle == nil {
            if !FileManager.default.fileExists(atPath: u.path) { FileManager.default.createFile(atPath: u.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) }
            handle = try? FileHandle(forWritingTo: u)
            _ = try? handle?.seekToEnd()
        }
        // Kept for the next go if it can't be written, for example with a full phone.
        do { guard let handle else { return }; try handle.write(contentsOf: RecordLog.encode(waiting)); waiting = [] } catch { try? handle?.close(); handle = nil }
        if waiting.count > 5000 { waiting.removeFirst(1000) }
    }

    func finish(trip: TripSummary, health: HealthReport?) {
        guard let id = current else { return }
        add(trip: trip, health: health)
        try? handle?.close(); handle = nil
        current = nil; now = nil; waiting = []; saving = true
        let f = folder
        Task {
            let r = await Task.detached(priority: .userInitiated) { Self.putAway(f, id) }.value
            if let r, !list.contains(where: { $0.id == id }) { list.append(r); list.sort { $0.start > $1.start } }
            saving = false
        }
    }

    /// Looks at the session under way, so it can be listed and exported too.
    func refresh() async {
        guard let id = current else { now = nil; return }
        flush()
        let u = Self.log(folder, id)
        let r = await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: u)).flatMap { Recording.index(RecordLog.decode($0), id: id, bytes: $0.count) } }.value
        if current == id { now = r }
    }

    func delete(_ ids: Set<UUID>) {
        for id in ids where id != current {
            try? FileManager.default.removeItem(at: Self.log(folder, id)); try? FileManager.default.removeItem(at: Self.card(folder, id))
        }
        list.removeAll { ids.contains($0.id) }
    }
    var bytes: Int { list.reduce(0) { $0 + $1.bytes } }

    // MARK: Export

    /// Makes the chosen files: one on its own, or several in a zip.
    func export(_ chosen: [Recording], _ o: RecordExport.Options) async throws -> URL {
        if let id = current, chosen.contains(where: { $0.id == id }) { flush() }
        let list = chosen.sorted { $0.start < $1.start }, f = folder
        guard let first = list.first, let last = list.last else { throw OBDError("Pick at least one trip.") }
        let a = RecordExport.stamp(first.start, "yyyy-MM-dd"), b = RecordExport.stamp(last.start, "yyyy-MM-dd")
        let title = "Kluger " + (a == b ? a : "\(a) to \(b)")
        let base = FileManager.default.temporaryDirectory.appending(path: "Export")
        let dir = base.appending(path: title)
        try? FileManager.default.removeItem(at: base)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        try await Task.detached(priority: .userInitiated) {
            // The mark at the start tells Excel the text is UTF-8, or it spoils the degree signs.
            func save(_ s: String, _ name: String) throws { try Data(("\u{FEFF}" + s).utf8).write(to: dir.appending(path: name)) }
            if o.summary { try save(RecordExport.summary(list), "\(title) summary.csv") }
            if o.codes { try save(RecordExport.codes(list), "\(title) codes.csv") }
            var used = Set<String>()
            if o.readings {
                for r in list {
                    try autoreleasepool {
                        let lines = RecordLog.decode(try Data(contentsOf: Self.log(f, r.id)))
                        try save(RecordExport.readings(lines, location: o.location), RecordExport.name(RecordExport.stamp(r.start, "yyyy-MM-dd HH.mm") + " readings", "csv", used: &used))
                    }
                }
            }
        }.value
        if o.report { try Self.pdf(RecordExport.html(list)).write(to: dir.appending(path: "\(title) report.pdf")) }

        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        guard files.count > 1 else { if let one = files.first { return one }; throw OBDError("Pick what to include.") }
        return try await Task.detached(priority: .userInitiated) {
            let zip = base.appending(path: "\(title).zip")
            var problem: NSError?, failed: Error?
            NSFileCoordinator().coordinate(readingItemAt: dir, options: .forUploading, error: &problem) { u in
                do { try FileManager.default.copyItem(at: u, to: zip) } catch { failed = error }
            }
            if let e = problem ?? failed { throw e }
            return zip
        }.value
    }

    private final class Page: UIPrintPageRenderer {
        override var paperRect: CGRect { CGRect(x: 0, y: 0, width: 595, height: 842) }   // A4
        override var printableRect: CGRect { paperRect.insetBy(dx: 40, dy: 44) }
    }
    static func pdf(_ html: String) -> Data {
        let p = Page(), out = NSMutableData()
        p.addPrintFormatter(UIMarkupTextPrintFormatter(markupText: html), startingAtPageAt: 0)
        UIGraphicsBeginPDFContextToData(out, p.paperRect, [kCGPDFContextTitle as String: "Kluger engine report"])
        let n = max(1, p.numberOfPages)
        p.prepare(forDrawingPages: NSRange(location: 0, length: n))
        for i in 0..<n { UIGraphicsBeginPDFPage(); p.drawPage(at: i, in: p.paperRect) }
        UIGraphicsEndPDFContext()
        return out as Data
    }
}
