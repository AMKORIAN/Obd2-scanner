import Foundation

/// Decides when the app should take it easy. It eases off at once, but only picks up again after the phone has stayed cooler for a while.
struct HeatRule {
    static let settle: TimeInterval = 30
    private(set) var calm = false
    private var coolSince: Date?

    /// Returns true when `calm` changed.
    mutating func update(hot: Bool, at now: Date = Date()) -> Bool {
        if hot { coolSince = nil; defer { calm = true }; return !calm }
        guard calm else { return false }
        guard let c = coolSince else { coolSince = now; return false }
        guard now.timeIntervalSince(c) >= Self.settle else { return false }
        calm = false; coolSince = nil
        return true
    }
}
