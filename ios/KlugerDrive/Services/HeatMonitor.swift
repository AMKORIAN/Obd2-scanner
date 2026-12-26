import SwiftUI

/// Watches how hot the iPhone is. A dash in the sun with the map and screen on all day can get it there.
@MainActor @Observable final class HeatMonitor {
    /// While true, the map is plain and anything that isn't needed for driving slows down.
    private(set) var calm = false
    @ObservationIgnored var onChange: ((Bool) -> Void)?
    @ObservationIgnored private var rule = HeatRule()
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var cooling: Task<Void, Never>?
    #if DEBUG
    /// Lets the tests heat the phone up.
    @ObservationIgnored var pretend: ProcessInfo.ThermalState? { didSet { check() } }
    #endif

    func start() {
        guard watch == nil else { return }
        check()
        watch = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: ProcessInfo.thermalStateDidChangeNotification).map({ _ in () }) { self?.check() }
        }
    }

    private var level: ProcessInfo.ThermalState {
        #if DEBUG
        if let p = pretend { return p }
        #endif
        return ProcessInfo.processInfo.thermalState
    }

    private func check() {
        if rule.update(hot: level == .serious || level == .critical) { calm = rule.calm; onChange?(calm) }
        guard calm, cooling == nil else { return }
        // iOS only reports changes, so keep looking until it has been cool long enough.
        cooling = Task { [weak self] in
            while let self, self.calm {
                try? await Task.sleep(for: .seconds(5))
                self.check()
            }
            self?.cooling = nil
        }
    }
}

private struct CalmKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True while the phone is too hot for extras.
    var calm: Bool { get { self[CalmKey.self] } set { self[CalmKey.self] = newValue } }
}
