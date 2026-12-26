import Foundation

/// When to go looking for the adapter without being asked.
enum ConnectRule {
    /// The car's own Bluetooth audio. It can start the app, but it knows nothing about the engine.
    static let carAudio = "207FM"
    static func isCarAudio(_ name: String?) -> Bool { name.map { $0.uppercased().filter { $0.isLetter || $0.isNumber }.contains(carAudio) } ?? false }

    /// `busy` is a connection that's live or under way.
    static func shouldStart(automatic: Bool, remembered: Bool, onPurpose: Bool, demo: Bool, busy: Bool) -> Bool {
        automatic && remembered && !onPurpose && !demo && !busy
    }
}
