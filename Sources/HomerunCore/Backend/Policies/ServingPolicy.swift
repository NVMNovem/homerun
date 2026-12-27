import Foundation

/// Whether this Mac takes new jobs in a power and thermal state (M3.1), and whether it keeps the
/// Mac awake. Pausing never stops a busy job: idle runners are removed, running jobs finish, and the
/// routing variable and heartbeat say the Mac is away so new jobs can go to GitHub-hosted runners.
public enum ServingPolicy {
    public struct Decision: Sendable, Equatable {
        /// Why new jobs are not taken, for a person. Nil: serve.
        public var pauseReason: String?
        /// Hold off idle sleep while serving: only while not paused.
        public var keepAwake: Bool

        public var serves: Bool { pauseReason == nil }
    }

    /// Below this charge a Mac on battery takes no new jobs, even when it may serve on battery.
    public static let minimumBatteryPercent = 20

    /// `servesOnBattery`: the person let this Mac take jobs on battery
    /// (``PoolConfiguration/servesOnBattery``). An unknown charge counts as too low.
    public static func decide(_ state: PowerState, servesOnBattery: Bool = false) -> Decision {
        if state.sleeping {
            return Decision(pauseReason: "The Mac is going to sleep.", keepAwake: false)
        }
        if state.onBattery {
            if !servesOnBattery {
                return Decision(pauseReason: "On battery: Homerun takes jobs again when the Mac is plugged in.", keepAwake: false)
            }
            guard let percent = state.batteryPercent else {
                return Decision(pauseReason: "On battery with an unknown charge: Homerun takes jobs again when the Mac is plugged in.",
                                keepAwake: false)
            }
            if percent < minimumBatteryPercent {
                return Decision(pauseReason: "The battery is below \(minimumBatteryPercent)%: Homerun takes jobs again when the Mac is plugged in.",
                                keepAwake: false)
            }
        }
        switch state.thermal {
        case .serious, .critical:
            return Decision(pauseReason: "The Mac is too hot: Homerun takes jobs again when it has cooled down.",
                            keepAwake: false)
        case .nominal, .fair:
            return Decision(pauseReason: nil, keepAwake: true)
        }
    }
}
