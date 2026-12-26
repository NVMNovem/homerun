import Foundation

/// How many macOS VMs may exist on this Mac at once: two, as macOS's licence allows and
/// Virtualization.framework enforces (spike S3: a third is refused). Idle runners and the build VM
/// count too, unlike in the memory budget, because a VM counts from the moment it starts.
public enum MacVirtualMachineLimit {
    public static let maximum = 2

    /// Whether another VM of `os` may start next to `running` macOS VMs. Linux VMs have no limit.
    public static func allows(_ os: RunnerOS, running: Int) -> Bool {
        os != .macOS || running < maximum
    }

    /// Why these environments cannot be served together, for a person. An organisation keeps one
    /// idle runner per environment, so with a third macOS environment one would never get a VM.
    public static func problem(environments: [RunnerEnvironment], scope: RunnerScope) -> String? {
        guard scope.isOrganization, environments.filter({ $0.os == .macOS }).count > maximum else { return nil }
        return "an organisation can have at most \(maximum) macOS environments, because macOS allows \(maximum) macOS VMs at once"
    }
}
