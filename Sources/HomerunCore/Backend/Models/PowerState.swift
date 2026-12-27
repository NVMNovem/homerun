import Foundation

/// What the Mac's power and temperature are doing, as far as serving cares (M3.1).
public struct PowerState: Sendable, Equatable, Codable {
    public enum Thermal: String, Sendable, Equatable, Codable, CaseIterable {
        case nominal, fair, serious, critical
    }

    public var onBattery: Bool
    /// Charge of the built-in battery, 0 to 100. Nil: there is none, or it cannot be read.
    public var batteryPercent: Int?
    public var thermal: Thermal
    /// The Mac is about to sleep (lid closed, Apple menu Sleep, or idle sleep on battery).
    public var sleeping: Bool

    public init(onBattery: Bool = false, batteryPercent: Int? = nil, thermal: Thermal = .nominal, sleeping: Bool = false) {
        self.onBattery = onBattery
        self.batteryPercent = batteryPercent
        self.thermal = thermal
        self.sleeping = sleeping
    }
}
