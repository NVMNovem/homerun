import Foundation

/// One step of the app's first run, in order. Each step is done when the Mac's state says so, so
/// the first run picks up where it left off after a quit, and a person who set up with the CLI
/// skips it.
public enum OnboardingStep: String, Sendable, Equatable, CaseIterable, Codable {
    /// This Mac cannot run Homerun (not Apple silicon, older macOS, too little memory or disk, a
    /// broken install). Nothing can be done in the app; the checks say why.
    case systemCheck
    /// The Linux kernel for job VMs is missing.
    case kernel
    /// The agent is not registered with launchd, waits for approval in Login Items, or does not
    /// answer.
    case agent
    /// No GitHub access yet: sign in to a Homerun service, or paste a fine-grained token.
    case github
    /// Nothing to serve yet: an organisation and runner group, or repositories, plus the image.
    case scope
    /// Set up, but an environment's image is gone.
    case image
    case done

    public var title: String {
        switch self {
        case .systemCheck: "Check this Mac"
        case .kernel: "Linux kernel"
        case .agent: "Background agent"
        case .github: "Connect GitHub"
        case .scope: "Choose what to serve"
        case .image: "Runner image"
        case .done: "Done"
        }
    }
}

/// The first run's step machine: for every combination of check results, the next step.
public enum Onboarding {
    /// Checks that stop the first run at ``OnboardingStep/systemCheck``: nothing the app can fix.
    public static let blockingChecks: Set<String> = ["Mac", "Memory", "Disk", "VM helper"]

    /// - Parameters:
    ///   - localFacts: what the app sees itself (always known).
    ///   - agentFacts: what the agent reports; nil when it cannot be reached.
    ///   - agentRegistered: launchd has the agent enabled.
    ///   - configuration: what the agent serves; nil when nothing is set up.
    public static func step(localFacts: SystemFacts, agentFacts: SystemFacts?, agentRegistered: Bool,
                            configuration: PoolConfiguration?) -> OnboardingStep {
        if !blockers(localFacts).isEmpty { return .systemCheck }
        if !localFacts.kernelPresent { return .kernel }
        guard agentRegistered, let agentFacts else { return .agent }
        if agentFacts.credential == .none { return .github }
        guard configuration != nil else { return .scope }
        if agentFacts.environments.values.contains(false) { return .image }
        return .done
    }

    /// The failed checks that stop the first run, for the system check step.
    public static func blockers(_ facts: SystemFacts) -> [DoctorCheck] {
        Doctor.check(facts).filter { blockingChecks.contains($0.name) && $0.outcome == .failure }
    }

    /// The steps a person sees in the first run's progress list. The system check is only shown
    /// when it fails; image only when an image went missing after setup.
    public static func visibleSteps(current: OnboardingStep) -> [OnboardingStep] {
        var steps: [OnboardingStep] = [.kernel, .agent, .github, .scope]
        if current == .systemCheck { steps.insert(.systemCheck, at: 0) }
        if current == .image { steps.append(.image) }
        return steps
    }
}
