import Foundation

/// What the Mac's power and temperature are doing, as far as serving cares (M3.1).
public struct PowerState: Sendable, Equatable, Codable {
    public enum Thermal: String, Sendable, Equatable, Codable, CaseIterable {
        case nominal, fair, serious, critical
    }

    public var onBattery: Bool
    public var thermal: Thermal
    /// The Mac is about to sleep (lid closed, Apple menu Sleep, or idle sleep on battery).
    public var sleeping: Bool

    public init(onBattery: Bool = false, thermal: Thermal = .nominal, sleeping: Bool = false) {
        self.onBattery = onBattery
        self.thermal = thermal
        self.sleeping = sleeping
    }
}
