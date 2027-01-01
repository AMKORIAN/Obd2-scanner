import Foundation

/// When to go looking for the adapter without being asked.
enum ConnectRule {
    /// The car's own Bluetooth audio. It can start the app, but it knows nothing about the engine.
    static let carAudio = "207FM"
    static func isCarAudio(_ name: String?) -> Bool { name.map { $0.uppercased().filter { $0.isLetter || $0.isNumber }.contains(carAudio) } ?? false }

    /// Music starts once for each time the driver gets in. After a pause, a quick look at another app mustn't start it again.
    static func isNewDrive(away: TimeInterval?) -> Bool { away.map { $0 > 600 } ?? true }

    /// `busy` is a connection that's live or under way.
    static func shouldStart(automatic: Bool, remembered: Bool, onPurpose: Bool, demo: Bool, busy: Bool) -> Bool {
        automatic && remembered && !onPurpose && !demo && !busy
    }
}
