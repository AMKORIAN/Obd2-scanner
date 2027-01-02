import Foundation

/// When a position is good enough to be where the car is parked.
enum ParkingRule {
    static func usable(age: TimeInterval, accuracy: Double, limit: TimeInterval = 30) -> Bool {
        age <= limit && age > -5 && accuracy >= 0 && accuracy < 100
    }

    /// The car's Bluetooth audio went away. Picking another speaker, or a call, isn't leaving the car.
    static func leftCar(before: [String], now: [String], deviceGone: Bool) -> Bool {
        deviceGone && before.contains { ConnectRule.isCarAudio($0) } && !now.contains { ConnectRule.isCarAudio($0) }
    }
    /// Bluetooth can also drop out on the road, and that isn't a parking spot. Metres a second, negative when unknown.
    static func standing(speed: Double) -> Bool { speed < 3 }
}
