import Foundation

/// Whether this Mac takes new jobs in a power and thermal state (M3.1), and whether it keeps the
/// Mac awake. Pausing never stops a busy job: idle runners are removed, running jobs finish, and the
/// routing variable and heartbeat say the Mac is away so new jobs can go to GitHub-hosted runners.
public enum ServingPolicy {
    public struct Decision: Sendable, Equatable {
        /// Why new jobs are not taken, for a person. Nil: serve.
        public var pauseReason: String?
        /// Hold off idle sleep while serving: only on AC power and while not paused.
        public var keepAwake: Bool

        public var serves: Bool { pauseReason == nil }
    }

    public static func decide(_ state: PowerState) -> Decision {
        if state.sleeping {
            return Decision(pauseReason: "The Mac is going to sleep.", keepAwake: false)
        }
        if state.onBattery {
            return Decision(pauseReason: "On battery: Homerun takes jobs again when the Mac is plugged in.", keepAwake: false)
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
