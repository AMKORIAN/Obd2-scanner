import CoreLocation
import SwiftUI

struct CarAlert: Identifiable, Equatable {
    let id = UUID(); let title: String, detail: String, symbol: String, critical: Bool
}

/// Owns the adapter connection and turns raw readings into gauges, trips, codes and a health score.
@MainActor @Observable final class OBDManager {
    enum State: Equatable { case off, scanning, connecting(String), waiting(String), live, failed(String) }

    private(set) var state: State = .off
    private(set) var readings = Readings()
    private(set) var supported: Set<Int> = []
    private(set) var faults = FaultState()
    private(set) var health: HealthReport?
    private(set) var trip = TripSummary()
    private(set) var history: [String: [Double]] = [:]
    private(set) var found: [FoundAdapter] = []
    private(set) var adapterName = ""
    private(set) var vin: String?
    private(set) var protocolName = ""
    private(set) var isDemo = false
    private(set) var isScanningCodes = false
    private(set) var log: [String] = []
    private(set) var readsPerSecond = 0.0
    var alert: CarAlert?
    var codeError: String?

    @ObservationIgnored var onSpeak: ((String) -> Void)?
    /// What the real car's engine is doing. The demo car never reports.
    enum Engine { case started, stopped, resumed, tripEnded }
    @ObservationIgnored var onEngine: ((Engine) -> Void)?
    /// True from the first time the engine turns until the trip is over.
    @ObservationIgnored private(set) var tripRunning = false
    /// Called when the car reports its own odometer. Most cars this age don't.
    @ObservationIgnored var onOdometer: ((Double) -> Void)?
    /// Set while the iPhone is hot: what the warnings, speed and trip need is still read all the time, the rest now and then.
    @ObservationIgnored var calm = false
    @ObservationIgnored private var stopReported = false
    @ObservationIgnored private var lastSave = Date()
    @ObservationIgnored let trips: TripStore
    @ObservationIgnored let records: RecordStore
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private var elm: ELM327?
    @ObservationIgnored private var transport: OBDTransport?
    @ObservationIgnored private lazy var ble: BLETransport = makeBLE()
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var scan: Task<Void, Never>?
    @ObservationIgnored private var drive = DriveAnalyzer()
    /// The signposted limit where the car is, if it's known.
    @ObservationIgnored var postedLimit: (() -> Double?)?
    @ObservationIgnored private var healthModel = HealthAnalyzer()
    /// The same checks, but started afresh for each trip, so one drive never colours another's record.
    @ObservationIgnored private var tripHealth = HealthAnalyzer()
    @ObservationIgnored private var tripFrom = Date()
    @ObservationIgnored private var lastAutoScan = Date.distantPast
    @ObservationIgnored private var alerted: [String: Date] = [:]
    @ObservationIgnored private var engineOffSince: Date?
    @ObservationIgnored private var lastLitres = 0.0
    /// The driver disconnected on purpose. Kept until they tap Connect, even if the app is closed in between.
    @ObservationIgnored private var userStopped = UserDefaults.standard.bool(forKey: "stayDisconnected") { didSet { UserDefaults.standard.set(userStopped, forKey: "stayDisconnected") } }

    init(settings: Settings, trips: TripStore, records: RecordStore) { self.settings = settings; self.trips = trips; self.records = records }

    var isLive: Bool { state == .live }
    var engineRunning: Bool { isLive && (readings["rpm"] ?? 0) > 300 }
    var simulator: SimTransport? { transport as? SimTransport }
    func value(_ k: String) -> Double? { readings[k] }

    /// The real car's speed in km/h, if it was read in the last few seconds.
    var speedNow: Double? { isLive && !isDemo && Date().timeIntervalSince(lastReading) < 3 ? readings["speed"] : nil }

    @ObservationIgnored private var lastReading = Date.distantPast
    /// True once the car has answered in the last few seconds. iOS can pause the app, and then the readings are old.
    /// Waits a little for new ones, and for the reading named by `key` if the car has it.
    func fresh(pid: Int? = nil, key: String? = nil, wait: Double = 8) async -> Bool {
        let end = Date().addingTimeInterval(wait)
        while isLive {
            if Date().timeIntervalSince(lastReading) < 10, pid.map({ !supported.contains($0) }) ?? true || key.map({ readings[$0] != nil }) ?? true { return true }
            guard Date() < end else { return false }
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return false }
        }
        return false
    }

    /// Battery voltage: from the engine computer when it reports one, otherwise from the adapter's own meter.
    var volts: Double? { readings["volts"] }

    var fuelPercent: Double? {
        if let f = readings["fuelLevel"] { return f }
        return settings.tankLitres.map { $0 / Kluger.tankLitres * 100 }
    }
    var fuelIsEstimate: Bool { readings["fuelLevel"] == nil }
    var rangeKm: Double? { fuelPercent.map { $0 / 100 * Kluger.tankLitres / max(6, settings.economy) * 100 } }
    var litresPer100: Double? {
        guard let l = Kluger.litresPerHour(readings), let s = readings["speed"], s > 5 else { return nil }
        return min(40, l / s * 100)
    }

    var statusText: String {
        switch state {
        case .off: "Not connected"
        case .scanning: "Looking for your adapter"
        case .connecting(let s), .waiting(let s), .failed(let s): s
        case .live: isDemo ? "Demo car" : "Connected"
        }
    }

    // MARK: Connecting

    private var remembered: UUID? {
        get { UserDefaults.standard.string(forKey: "adapter").flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "adapter") }
    }
    var hasRememberedAdapter: Bool { UserDefaults.standard.string(forKey: "adapter") != nil }

    private func makeBLE() -> BLETransport {
        let b = BLETransport()
        b.onLog = { [weak self] in self?.note($0) }
        b.onFound = { [weak self] list in
            guard let self, self.state == .scanning else { return }
            self.found = list
            // One obvious adapter and nothing remembered: just connect to it.
            if let best = list.first, best.likely, list.filter(\.likely).count == 1 { self.pick(best) }
        }
        return b
    }

    private func note(_ s: String) {
        log.append("\(Date().formatted(date: .omitted, time: .standard))  \(s)")
        if log.count > 200 { log.removeFirst(50) }
    }
    var fullLog: String { (log + ["", "Adapter commands:"] + (elm?.log ?? []).map { "\($0.0) → \($0.1.replacingOccurrences(of: "\n", with: " / "))" }).joined(separator: "\n") }

    /// Called whenever the app opens or comes back to the front: goes straight for the adapter used before.
    /// Leaves a connection that's live or under way alone.
    func resume() {
        let busy = switch state { case .off, .waiting, .failed: false; case .scanning, .connecting, .live: true }
        guard ConnectRule.shouldStart(automatic: settings.autoConnect, remembered: remembered != nil, onPurpose: userStopped, demo: isDemo, busy: busy) else { return }
        ble.target = remembered
        open(ble, demo: false)
    }

    func connect() {
        userStopped = false
        stop(silent: true)
        if let id = remembered { ble.target = id; open(ble, demo: false); return }
        state = .scanning; found = []
        scan = Task {
            do { try await ble.scan() } catch { if !Task.isCancelled { state = .failed(error.localizedDescription) }; return }
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled, state == .scanning, found.isEmpty { ble.stopScan(); state = .failed("No adapter found. Plug it in, turn the ignition on and try again.") }
        }
    }

    func pick(_ a: FoundAdapter) { ble.target = a.id; open(ble, demo: false) }
    func forgetAdapter() { remembered = nil; disconnect() }
    func chooseAnother() { remembered = nil; connect() }
    func startDemo() { stop(silent: true); open(SimTransport(), demo: true) }

    /// Leaving the demo car doesn't count as disconnecting from the real one.
    func disconnect() { if !isDemo { userStopped = true }; stop(silent: false) }

    private func stop(silent: Bool) {
        retry?.cancel(); poll?.cancel(); scan?.cancel()
        finishTrip(); endTrip()
        elm?.close(); elm = nil
        let t = transport; transport = nil
        t?.onDisconnect = nil; t?.disconnect()
        ble.stopScan()
        isDemo = false; readings = Readings(); history = [:]; supported = []; faults = FaultState(); health = nil
        if !silent { state = .off }
    }

    private func open(_ t: OBDTransport, demo: Bool) {
        retry?.cancel(); poll?.cancel(); scan?.cancel()
        transport = t; isDemo = demo
        state = .connecting("Connecting")
        poll = Task { [weak self] in await self?.session(t) }
    }

    private func session(_ t: OBDTransport) async {
        do {
            try await t.connect()
            try Task.checkCancellation()
            // Only an adapter that really linked is worth coming back to.
            if let b = t as? BLETransport { remembered = b.target }
            let e = ELM327(t)
            elm = e
            t.onDisconnect = { [weak self, weak e] in e?.close(); self?.dropped() }
            try await e.start { state = .connecting($0) }
            adapterName = t.name; protocolName = e.protocolName
            note("Car answered over \(e.protocolName)")
            supported = try await e.supported()
            vin = await e.info(2)
            var r = Readings()
            // The fuel level changes slowly and its turn comes round late, so it's read once here too.
            for p in PIDTable.staticPIDs.union([0x2F]) where supported.contains(p) { if let d = try await e.query(1, p).first { PIDTable.decode(p, d, into: &r) } }
            try Task.checkCancellation()
            readings = r
            faults = FaultState(); health = nil; codeError = nil
            tripFrom = Date()
            drive = DriveAnalyzer(); healthModel = HealthAnalyzer(); tripHealth = HealthAnalyzer(); trip = TripSummary(); lastLitres = 0; engineOffSince = nil
            beginTrip()
            records.add(r)
            state = .live
            await scanCodes()
            try await pollLoop(e)
        } catch {
            guard !Task.isCancelled else { return }
            note(error.localizedDescription)
            elm?.close(); elm = nil
            t.onDisconnect = nil; t.disconnect()
            if ble.wrongDevice { ble.wrongDevice = false; ble.target = nil; remembered = nil }
            finishTrip()
            lostCar()
            state = isDemo || remembered == nil ? .failed(error.localizedDescription) : .waiting(error.localizedDescription)
            scheduleRetry()
        }
    }

    /// Old readings would hide the GPS speed. The spot is only a parking spot if the car had stopped.
    private func lostCar() {
        engineMayHaveStopped()
        readings = Readings()
        endTrip()
    }

    /// Reported once per stop, as early as it shows: a minute later the phone may have left the car.
    private func engineMayHaveStopped() {
        guard tripRunning, !stopReported, (readings["speed"] ?? 99) < 5 else { return }
        stopReported = true
        onEngine?(.stopped)
    }
    private func endTrip() {
        guard tripRunning else { return }
        tripRunning = false; stopReported = false
        onEngine?(.tripEnded)
    }
    private func engineTurning() {
        guard !isDemo else { return }
        if !tripRunning { tripRunning = true; stopReported = false; onEngine?(.started) }
        else if stopReported { stopReported = false; onEngine?(.resumed) }
    }

    /// Saves the drive so far, so a crash can't lose it.
    func checkpoint() { lastSave = Date(); if isLive { trips.checkpoint(drive.trip, demo: isDemo, health: healthRecord); records.add(trip: drive.trip, health: healthNow) } }

    private func beginTrip() {
        trips.begin()
        records.begin(trips.current, car: CarDetails(vin: vin, link: protocolName, adapter: adapterName, demo: isDemo))
    }

    /// Codes only count if they were read during this trip.
    private var tripFaults: FaultState { (faults.scannedAt ?? .distantPast) >= tripFrom ? faults : FaultState() }
    private var healthRecord: TripHealth? { isDemo ? nil : tripHealth.snapshot(tripFaults) }
    private var healthNow: HealthReport? { tripHealth.hasData || tripFaults.scannedAt != nil ? tripHealth.evaluate(tripFaults) : nil }

    private func dropped() {
        poll?.cancel()
        elm = nil
        finishTrip()
        lostCar()
        state = .waiting("The adapter disconnected")
        // It was there a moment ago, so look again soon. This also covers a link that ended while another app was open.
        scheduleRetry(after: 2)
    }

    /// Keeps trying quietly, so the app picks the car up when the ignition comes on.
    private func scheduleRetry(after wait: Double = 20) {
        guard settings.autoConnect, !isDemo, remembered != nil else { return }
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            // Trying from the background would keep waking the adapter while the car is parked.
            while UIApplication.shared.applicationState != .active {
                try? await Task.sleep(for: .seconds(15))
                if Task.isCancelled { return }
            }
            self.resume()
        }
    }

    // MARK: Polling

    private func pollLoop(_ e: ELM327) async throws {
        let fast = PIDTable.fastPIDs.filter { supported.contains($0) && !($0 == 0x0B && supported.contains(0x10)) }
        let medium = PIDTable.mediumPIDs.filter { supported.contains($0) }
        let slow = supported.filter { p in PIDTable.definitions[p] != nil && !PIDTable.specialPIDs.contains(p) && !PIDTable.staticPIDs.contains(p)
            && !fast.contains(p) && !medium.contains(p) }.sorted()
        guard !fast.isEmpty else { throw OBDError("The car connected but shares no live data.") }
        var mi = 0, si = 0, cycle = 0, misses = 0, reads = 0
        var windowStart = Date(), lastVolts = Date.distantPast, lastHealth = Date.distantPast
        while !Task.isCancelled {
            var list = fast
            // Coolant, voltage, fuel trims and the fuel system take turns here, so warnings and averages stay sound.
            if !medium.isEmpty { list.append(medium[mi % medium.count]); mi += 1 }
            if !slow.isEmpty, !calm || cycle % 5 == 0 { list.append(slow[si % slow.count]); si += 1 }
            var r = readings, fresh = Readings(), got = false
            let began = Date()
            for p in list {
                if Task.isCancelled { return }
                do {
                    if let d = try await e.query(1, p).first { PIDTable.decode(p, d, into: &r); PIDTable.decode(p, d, into: &fresh); got = true; reads += 1 }
                } catch { if e.closed { throw error } }
            }
            // iOS paused the app in the middle of that: start again rather than mix in readings from before.
            if Date().timeIntervalSince(began) > 60 { readings.numbers = [:]; continue }
            misses = got ? 0 : misses + 1
            if got { lastReading = Date() }
            // Turning the key off silences the engine computer at once.
            if misses == 1 { engineMayHaveStopped() }
            if misses > 3 { throw OBDError("The ignition looks off. I'll reconnect when the car is on.") }
            if !supported.contains(0x42), Date().timeIntervalSince(lastVolts) > 5 {
                lastVolts = Date()
                if let u = await e.voltage() { r.numbers["volts"] = u; fresh.numbers["volts"] = u }
            }
            if Task.isCancelled { return }
            readings = r
            records.add(fresh)
            process()
            cycle += 1
            if cycle % 5 == 0 { record() }
            if Date().timeIntervalSince(lastHealth) > (calm ? 10 : 2) { lastHealth = Date(); health = healthModel.evaluate(faults) }
            let span = Date().timeIntervalSince(windowStart)
            if span > 2 { readsPerSecond = Double(reads) / span; reads = 0; windowStart = Date() }
            if calm { try? await Task.sleep(for: .milliseconds(400)) }
        }
    }

    private func record() {
        for (k, v) in readings.numbers { history[k, default: []].append(v); if history[k]!.count > 120 { history[k]!.removeFirst(20) } }
    }

    private func process() {
        let now = Date(), t = now.timeIntervalSince1970
        drive.speedLimit = settings.speedLimit
        drive.posted = isDemo ? nil : postedLimit?()
        healthModel.ingest(readings, at: t)
        tripHealth.ingest(readings, at: t)
        rescanIfNeeded()
        report(drive.ingest(readings, at: t))
        trip = drive.trip
        if !isDemo, let km = readings["odometer"], km > 0 { onOdometer?(km) }
        trips.sample(readings, trip: trip)

        let used = trip.litres - lastLitres
        if used > 0.05, !isDemo {
            lastLitres = trip.litres
            if readings["fuelLevel"] == nil, let l = settings.tankLitres { settings.tankLitres = max(0, l - used) }
            if let e = trip.economy, trip.km > 5 { settings.economy += (e - settings.economy) * 0.02 }
        }

        if let c = readings["coolant"], c >= 108 { show("Engine is running hot", "Coolant is \(Int(c)) °C. Stop somewhere safe and let it cool.", "thermometer.high", true, key: "hot", every: 120) }
        if let u = volts, engineRunning, trip.duration > 60, u < 12.8 { show("Battery isn't charging", "\(u.formatted(.number.precision(.fractionLength(1)))) volts with the engine running.", "bolt.trianglebadge.exclamationmark.fill", true, key: "volts", every: 600) }
        if let f = fuelPercent, f < 14 { show("Fuel is getting low", rangeKm.map { "About \(Int($0)) km left." } ?? "", "fuelpump.fill", false, key: "fuel", every: 3600) }

        if now.timeIntervalSince(lastSave) >= 60 { checkpoint() }

        if (readings["rpm"] ?? 0) < 300 {
            engineMayHaveStopped()
            if engineOffSince == nil { engineOffSince = now }
            if let s = engineOffSince, now.timeIntervalSince(s) > 60, trip.km > 0.2 || tripRunning {
                finishTrip(); endTrip()
                lastLitres = 0; beginTrip()
            }
        } else { engineOffSince = nil; engineTurning() }
    }

    private func report(_ list: [DriveAnalyzer.Output]) {
        for o in list {
            switch o {
            case .event(let e):
                trips.mark(e)
                records.add(event: e.label)
                if settings.driveCoach { onSpeak?(e.label) }
            case .zeroTo100(let s): show("0–100 in \(s.formatted(.number.precision(.fractionLength(1)))) seconds", "Saved with this trip.", "stopwatch.fill", false, key: "launch")
            }
        }
    }
    /// A new GPS position, for judging how bends were taken.
    func moved(_ l: CLLocation) {
        guard isLive, !isDemo, l.course >= 0, l.courseAccuracy >= 0, l.courseAccuracy <= 15, l.horizontalAccuracy <= 25 else { return }
        report(drive.bend(course: l.course, speed: max(0, l.speed), at: l.timestamp.timeIntervalSince1970))
    }

    /// Call this before anything is cleared: the health record is made from the readings and codes still here.
    private func finishTrip() {
        records.finish(trip: drive.trip, health: healthNow)
        trips.finish(drive.trip, demo: isDemo, health: healthRecord)
        drive = DriveAnalyzer(); tripHealth = HealthAnalyzer(); trip = TripSummary(); tripFrom = Date()
    }

    /// Codes are read when the car connects. A new trip on the same connection, or a long one, reads them again.
    private func rescanIfNeeded() {
        guard tripRunning, !isScanningCodes, Date().timeIntervalSince(lastAutoScan) > 60 else { return }
        let last = faults.scannedAt ?? .distantPast
        guard last < tripFrom || Date().timeIntervalSince(last) > 900 else { return }
        lastAutoScan = Date()
        Task { await scanCodes() }
    }

    private func show(_ title: String, _ detail: String, _ symbol: String, _ critical: Bool, key: String, every: Double = 5) {
        if let l = alerted[key], Date().timeIntervalSince(l) < every { return }
        alerted[key] = Date()
        alert = CarAlert(title: title, detail: detail, symbol: symbol, critical: critical)
        onSpeak?(title + ". " + detail)
    }

    // MARK: Trouble codes

    func scanCodes() async {
        guard let e = elm, !isScanningCodes else { return }
        isScanningCodes = true; codeError = nil
        defer { isScanningCodes = false }
        do {
            var f = FaultState()
            f.stored = try await e.readDTCs(3)
            f.pending = (try? await e.readDTCs(7)) ?? []
            f.permanent = (try? await e.readDTCs(0x0A)) ?? []
            if let d = try await e.query(1, 1).first { f.monitors = MonitorStatus(d) }
            f.scannedAt = Date()
            faults = f
            records.add(f)
            health = healthModel.evaluate(f)
        } catch { codeError = error.localizedDescription }
    }

    func clearCodes() async {
        guard let e = elm else { return }
        do {
            guard try await e.clearDTCs() else { codeError = "The car refused. Turn the engine off, leave the ignition on, and try again."; return }
            records.add(event: "Codes cleared")
            healthModel = HealthAnalyzer()
            await scanCodes()
        } catch { codeError = error.localizedDescription }
    }
}
