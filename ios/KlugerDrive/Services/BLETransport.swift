import CoreBluetooth

struct FoundAdapter: Identifiable { let id: UUID, name: String, rssi: Int, likely: Bool }

/// Native Bluetooth link to the OBD adapter. The Vgate iCar Pro appears as "IOS-Vlink".
@MainActor final class BLETransport: NSObject, OBDTransport, CBCentralManagerDelegate, CBPeripheralDelegate {
    private struct Layout { let service: String, notify: String?, write: String? }
    // Same adapter list as the web scanner's js/elm.js.
    private let layouts = [
        Layout(service: "18F0", notify: "2AF0", write: "2AF1"),
        Layout(service: "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2", notify: "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F", write: "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F"),
        Layout(service: "FFF0", notify: "FFF1", write: "FFF2"),
        Layout(service: "FFE0", notify: "FFE1", write: "FFE1"),
        Layout(service: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E", notify: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E", write: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"),
        Layout(service: "49535343-FE7D-4AE5-8FA9-9FAFD205E455", notify: nil, write: nil),
    ]
    private static let likelyNames = ["vlink", "v-link", "obd", "vgate", "icar", "veepeak", "konnwei", "carista", "viecar", "elm"]

    var name: String { peripheral?.name ?? "OBD adapter" }
    var onData: ((String) -> Void)?
    var onDisconnect: (() -> Void)?
    var onFound: (([FoundAdapter]) -> Void)?
    var onLog: ((String) -> Void)?

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var peers: [UUID: (CBPeripheral, FoundAdapter)] = [:]
    private var tx: CBCharacteristic?, rx: CBCharacteristic?
    private var waitingServices = 0
    private var powerWaiter: CheckedContinuation<Void, Error>?
    private var linkWaiter: CheckedContinuation<Void, Error>?
    private var attempt = 0
    private var ready = false
    var target: UUID?
    /// Set when the chosen device turned out to be the car's Bluetooth audio.
    var wrongDevice = false

    private func powerOn() async throws {
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
        switch central!.state {
        case .poweredOn: return
        case .unknown, .resetting:
            powerWaiter?.resume(throwing: CancellationError())
            try await withCheckedThrowingContinuation { powerWaiter = $0 }
        default: throw Self.stateError(central!.state)
        }
    }

    private static func stateError(_ s: CBManagerState) -> OBDError {
        switch s {
        case .unauthorized: OBDError("Bluetooth is not allowed for Kluger Drive. Turn it on in iPhone Settings > Apps > Kluger Drive.")
        case .poweredOff: OBDError("Bluetooth is off. Turn it on in Control Centre.")
        default: OBDError("Bluetooth isn't available on this device.")
        }
    }

    func scan() async throws {
        try await powerOn()
        peers = [:]
        onLog?("Scanning for adapters")
        central?.scanForPeripherals(withServices: nil)
    }
    func stopScan() { if central?.state == .poweredOn { central?.stopScan() } }

    func connect() async throws {
        try await powerOn()
        guard let target else { throw OBDError("Pick your adapter first.") }
        guard let p = peers[target]?.0 ?? central?.retrievePeripherals(withIdentifiers: [target]).first else {
            throw OBDError("That adapter isn't in range.")
        }
        guard !ConnectRule.isCarAudio(p.name) else { wrongDevice = true; throw OBDError("\(ConnectRule.carAudio) is the car's Bluetooth audio, not the OBD adapter.") }
        stopScan()
        finish(CancellationError())
        peripheral = p
        p.delegate = self
        ready = false
        attempt += 1
        // A link that is still closing would report its goodbye to this attempt, so let it finish first.
        if p.state != .disconnected {
            central?.cancelPeripheralConnection(p)
            for _ in 0..<30 where p.state != .disconnected { try await Task.sleep(for: .milliseconds(100)) }
        }
        try Task.checkCancellation()
        let n = attempt
        onLog?("Connecting to \(p.name ?? "adapter")")
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            linkWaiter = c
            central?.connect(p)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(15))
                if self.attempt == n, self.linkWaiter != nil {
                    self.central?.cancelPeripheralConnection(p)
                    self.finish(OBDError("The adapter didn't respond. Check it's plugged in, and close any other app that uses it."))
                }
            }
        }
    }

    private func finish(_ e: Error?) {
        guard let w = linkWaiter else { return }
        linkWaiter = nil
        if let e { onLog?("Failed: \(e.localizedDescription)"); w.resume(throwing: e) } else { ready = true; w.resume() }
    }

    func disconnect() {
        stopScan()
        ready = false
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        finish(CancellationError())
    }

    func write(_ text: String) throws {
        guard let p = peripheral, let tx, p.state == .connected else { throw OBDError("The adapter disconnected.") }
        let type: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let data = Data(text.utf8)
        for i in stride(from: 0, to: data.count, by: 20) { p.writeValue(data.subdata(in: i..<min(i + 20, data.count)), for: tx, type: type) }
    }

    // MARK: Central

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state != .unknown, c.state != .resetting, let w = powerWaiter {
            powerWaiter = nil
            if c.state == .poweredOn { w.resume() } else { w.resume(throwing: Self.stateError(c.state)) }
        }
        if c.state == .poweredOff {
            finish(Self.stateError(.poweredOff))
            if ready { ready = false; onDisconnect?() }
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi: NSNumber) {
        guard let n = ad[CBAdvertisementDataLocalNameKey] as? String ?? p.name, !n.isEmpty, !ConnectRule.isCarAudio(n), !ConnectRule.isCarAudio(p.name) else { return }
        let likely = Self.likelyNames.contains { n.lowercased().contains($0) }
        peers[p.identifier] = (p, FoundAdapter(id: p.identifier, name: n, rssi: rssi.intValue, likely: likely))
        onFound?(peers.values.map(\.1).sorted { ($0.likely ? 1 : 0, $0.rssi) > ($1.likely ? 1 : 0, $1.rssi) })
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        onLog?("Linked, looking for the serial service")
        tx = nil; rx = nil
        p.discoverServices(nil)
    }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        finish(error ?? OBDError("Couldn't connect to the adapter."))
    }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p.identifier == peripheral?.identifier else { return }
        onLog?("Disconnected\(error.map { ": " + $0.localizedDescription } ?? "")")
        finish(error ?? OBDError("The adapter hung up."))
        if ready { ready = false; onDisconnect?() }
    }

    // MARK: Peripheral

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        let services = p.services ?? []
        guard error == nil, !services.isEmpty else { finish(error ?? OBDError("The adapter has no services.")); return }
        waitingServices = services.count
        for s in services { p.discoverCharacteristics(nil, for: s) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        waitingServices -= 1
        guard waitingServices == 0 else { return }
        let services = p.services ?? []
        func canNotify(_ c: CBCharacteristic) -> Bool { !c.properties.isDisjoint(with: [.notify, .indicate]) }
        func canWrite(_ c: CBCharacteristic) -> Bool { !c.properties.isDisjoint(with: [.write, .writeWithoutResponse]) }
        func pick(_ s: CBService, _ l: Layout?) -> Bool {
            let cs = s.characteristics ?? []
            let r = cs.first { c in l?.notify.map { c.uuid == CBUUID(string: $0) } ?? canNotify(c) }
            let t = cs.first { c in l?.write.map { c.uuid == CBUUID(string: $0) } ?? canWrite(c) }
            guard let r, let t, canNotify(r), canWrite(t) else { return false }
            rx = r; tx = t
            onLog?("Using service \(s.uuid.uuidString)")
            return true
        }
        let known = layouts.contains { l in services.first { $0.uuid == CBUUID(string: l.service) }.map { pick($0, l) } ?? false }
        if !known, !services.contains(where: { pick($0, nil) }) {
            central?.cancelPeripheralConnection(p)
            finish(OBDError("That device isn't an OBD adapter."))
            return
        }
        p.setNotifyValue(true, for: rx!)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        if c.uuid == rx?.uuid { finish(error) }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        if let d = c.value { onData?(String(decoding: d, as: UTF8.self)) }
    }
}
