import Foundation

/// When a position is good enough to be where the car is parked.
enum ParkingRule {
    static func usable(age: TimeInterval, accuracy: Double, limit: TimeInterval = 30) -> Bool {
        age <= limit && age > -5 && accuracy >= 0 && accuracy < 100
    }
}
