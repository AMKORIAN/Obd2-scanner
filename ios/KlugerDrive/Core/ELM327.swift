import Foundation

@MainActor protocol OBDTransport: AnyObject {
    var name: String { get }
    var onData: ((String) -> Void)? { get set }
    var onDisconnect: (() -> Void)? { get set }
    func connect() async throws
    func write(_ text: String) throws
    func disconnect()
}

struct OBDError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// Text-level parsing of ELM327 replies. Pure functions, so they can be tested without a car.
enum ELMParser {
    private static let errors = ["NO DATA", "UNABLE TO CONNECT", "CAN ERROR", "BUS ERROR", "BUS BUSY", "STOPPED", "FB ERROR",
                                 "DATA ERROR", "BUFFER FULL", "LV RESET", "ACT ALERT", "<RX ERROR"]

    static func isError(_ r: String) -> Bool {
        if errors.contains(where: r.contains) { return true }
        if r.range(of: #"BUS INIT:\s*\.*ERROR"#, options: .regularExpression) != nil { return true }
        return r.split(separator: "\n").contains { $0 == "?" || $0.hasPrefix("ERROR") }
    }

    static func clean(_ raw: String, command: String) -> String {
        let cmd = command.replacingOccurrences(of: " ", with: "")
        return raw.replacingOccurrences(of: "\0", with: "")
            .components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { line -> String in
                // K-line cars answer "BUS INIT: OK41 00 ..." on one line; keep what follows the OK.
                guard line.uppercased().hasPrefix("BUS INIT"), !line.uppercased().contains("ERROR") else { return line }
                guard let ok = line.range(of: "OK") else { return "" }
                return String(line[ok.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            .filter { l in !l.isEmpty && l.replacingOccurrences(of: " ", with: "") != cmd && !l.uppercased().hasPrefix("SEARCHING") }
            .joined(separator: "\n")
    }

    static func hexBytes(_ s: Substring) -> [Int] {
        var out: [Int] = []; var i = s.startIndex
        while let j = s.index(i, offsetBy: 2, limitedBy: s.endIndex), i < s.endIndex {
            if let v = Int(s[i..<j], radix: 16) { out.append(v) }
            i = j
        }
        return out
    }

    /// Splits a reply into messages. Handles spaced or unspaced output, ISO-TP multi-frame replies and several ECUs.
    static func messages(_ resp: String) -> [[Int]] {
        var msgs: [(len: Int, bytes: [Int])] = []
        var inMulti = false
        for raw in resp.split(separator: "\n") {
            let l = raw.filter { !$0.isWhitespace }.uppercased()
            guard !l.isEmpty else { continue }
            if l.count == 3, let n = Int(l, radix: 16) { msgs.append((n, [])); inMulti = true; continue }
            let chars = Array(l)
            if chars.count >= 2, chars[1] == ":", chars[0].isHexDigit {
                if !inMulti { msgs.append((0, [])); inMulti = true }
                msgs[msgs.count - 1].bytes += hexBytes(l.dropFirst(2))
                continue
            }
            guard l.count % 2 == 0, l.allSatisfy(\.isHexDigit) else { continue }
            inMulti = false
            msgs.append((0, hexBytes(l[...])))
        }
        return msgs.map { $0.len > 0 ? Array($0.bytes.prefix($0.len)) : $0.bytes }
    }

    static func dtc(_ a: Int, _ b: Int) -> String {
        "\(Array("PCBU")[a >> 6])\((a >> 4) & 3)\(String(a & 0xF, radix: 16).uppercased())\(hex2(b))"
    }

    static func dtcs(_ resp: String, mode: Int, isCAN: Bool) -> [String] {
        var out: [String] = []
        for m in messages(resp) where m.first == mode + 0x40 {
            let b = Array(m.dropFirst(isCAN ? 2 : 1))
            for i in stride(from: 0, to: b.count - 1, by: 2) where b[i] != 0 || b[i + 1] != 0 {
                let c = dtc(b[i], b[i + 1])
                if !out.contains(c) { out.append(c) }
            }
        }
        return out
    }
}

/// ELM327 command driver. Commands run strictly one at a time.
@MainActor final class ELM327 {
    private let transport: OBDTransport
    private var buffer = ""
    private var pending: (id: Int, cont: CheckedContinuation<String, Error>)?
    private var counter = 0
    private var tail: Task<Void, Never>?
    private var stale = false
    private(set) var closed = false
    private(set) var isCAN = true
    private(set) var protocolName = "", version = ""
    private(set) var log: [(String, String)] = []

    init(_ t: OBDTransport) {
        transport = t
        t.onData = { [weak self] in self?.receive($0) }
    }

    private func receive(_ s: String) {
        buffer += s
        guard let i = buffer.firstIndex(of: ">") else { return }
        let resp = String(buffer[..<i])
        buffer = String(buffer[buffer.index(after: i)...])
        if let p = pending { pending = nil; p.cont.resume(returning: resp) }
    }

    func close() {
        closed = true
        if let p = pending { pending = nil; p.cont.resume(throwing: OBDError("The adapter disconnected.")) }
    }

    func send(_ cmd: String, timeout: Double = 3) async throws -> String {
        let previous = tail
        let work = Task { @MainActor () throws -> String in
            await previous?.value
            return try await self.exchange(cmd, timeout)
        }
        tail = Task { _ = try? await work.value }
        return try await work.value
    }

    private func exchange(_ cmd: String, _ timeout: Double) async throws -> String {
        if closed { throw OBDError("The adapter disconnected.") }
        // After a timeout the adapter may still answer late: let that reply arrive and drop it.
        if stale { stale = false; try? await Task.sleep(for: .milliseconds(350)) }
        buffer = ""
        counter += 1
        let id = counter
        let timer = Task { @MainActor in
            try await Task.sleep(for: .seconds(timeout))
            if let p = self.pending, p.id == id {
                self.pending = nil; self.stale = true
                p.cont.resume(throwing: OBDError("The adapter did not answer \(cmd)."))
            }
        }
        defer { timer.cancel() }
        let raw = try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, Error>) in
            pending = (id, c)
            do { try transport.write(cmd + "\r") } catch { pending = nil; c.resume(throwing: error) }
        }
        let clean = ELMParser.clean(raw, command: cmd)
        log.append((cmd, clean)); if log.count > 200 { log.removeFirst(50) }
        return clean
    }

    func start(_ step: (String) -> Void) async throws {
        step("Waking the adapter")
        var v = try? await send("ATZ", timeout: 6)
        if v == nil { v = try await send("ATZ", timeout: 6) }
        try? await Task.sleep(for: .milliseconds(200))
        for c in ["ATE0", "ATL0", "ATS0", "ATH0", "ATAT1", "ATST64", "ATSP0"] { _ = try? await send(c, timeout: 2) }
        version = (try? await send("ATI")) ?? v ?? ""
        step("Talking to the engine computer")
        let r = try await send("0100", timeout: 20)
        guard !ELMParser.isError(r), r.filter({ !$0.isWhitespace }).uppercased().contains("4100") else {
            throw OBDError("The adapter works, but the car didn't answer. Turn the ignition to ON or start the engine.")
        }
        let dpn = ((try? await send("ATDPN")) ?? "").replacingOccurrences(of: "A", with: "", options: .anchored)
        if let c = dpn.trimmingCharacters(in: .whitespaces).uppercased().first { isCAN = "6789ABC".contains(c) }
        protocolName = ((try? await send("ATDP")) ?? "").replacingOccurrences(of: "AUTO, ", with: "")
    }

    func query(_ mode: Int, _ pid: Int, extra: String = "", timeout: Double = 3) async throws -> [[Int]] {
        let r = try await send(hex2(mode) + hex2(pid) + extra, timeout: timeout)
        if ELMParser.isError(r) { return [] }
        return ELMParser.messages(r).filter { $0.count >= 2 && $0[0] == mode + 0x40 && $0[1] == pid }.map { Array($0.dropFirst(2)) }
    }

    func supported() async throws -> Set<Int> {
        var set: Set<Int> = []
        for base in stride(from: 0, through: 0xE0, by: 0x20) {
            if base > 0 && !set.contains(base) { break }
            let all = try await query(1, base, timeout: 5)
            if all.isEmpty { break }
            for d in all where d.count >= 4 {
                for i in 0..<32 where d[i >> 3] & (0x80 >> (i & 7)) != 0 { set.insert(base + i + 1) }
            }
        }
        return set
    }

    func readDTCs(_ mode: Int) async throws -> [String] {
        let r = try await send(hex2(mode), timeout: 8)
        if r.contains("NO DATA") { return [] }
        if ELMParser.isError(r) { throw OBDError("Couldn't read the codes: \(r)") }
        return ELMParser.dtcs(r, mode: mode, isCAN: isCAN)
    }

    /// Returns true when the ECU confirmed the clear.
    func clearDTCs() async throws -> Bool {
        ELMParser.messages(try await send("04", timeout: 8)).contains { $0.first == 0x44 }
    }

    func info(_ pid: Int) async -> String? {
        guard let r = try? await send("09" + hex2(pid), timeout: 6), !ELMParser.isError(r) else { return nil }
        let bytes = ELMParser.messages(r).filter { $0.count > 3 && $0[0] == 0x49 && $0[1] == pid }.flatMap { $0.dropFirst(3) }
        let s = String(bytes.filter { $0 >= 0x20 && $0 < 0x7F }.compactMap { UnicodeScalar($0).map(Character.init) }).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : s
    }

    func voltage() async -> Double? {
        guard let r = try? await send("ATRV"), let m = r.range(of: #"\d+(\.\d+)?"#, options: .regularExpression) else { return nil }
        return Double(r[m])
    }
}
