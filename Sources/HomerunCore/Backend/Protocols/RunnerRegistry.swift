import Foundation

/// The slice of GitHub the agent uses, whichever source mints runner configs (a fine-grained
/// token on the Mac, or the owner's Homerun service). A protocol so pool policy tests need no
/// network.
public protocol RunnerRegistry: Sendable {
    /// Registers a runner that accepts one job and then removes itself.
    /// - Parameter allowPublicRepository: the person allowed this public repository with a typed
    ///   confirmation. The pool's own gate already checked it; a Homerun service checks it again.
    func registerJITRunner(at target: RunnerTarget, name: String, labels: [String],
                           runnerGroupID: Int, allowPublicRepository: Bool) async throws -> JITRunner

    /// The runner, or nil when GitHub no longer knows it (it finished its one job).
    func runner(at target: RunnerTarget, id: Int) async throws -> RegisteredRunner?

    /// Every self-hosted runner registered at `target`.
    func runners(at target: RunnerTarget) async throws -> [RegisteredRunner]

    /// Removes a runner. Tolerates one that is already gone.
    func remove(at target: RunnerTarget, runnerID: Int) async throws

    /// Sets an Actions variable, creating it when it does not exist.
    func setVariable(at target: RunnerTarget, name: String, value: String) async throws

    /// Visibility and fork settings, for the safety gate.
    func repository(owner: String, name: String) async throws -> RepositoryFacts

    /// The runner group's public-repository setting, for the safety gate.
    func runnerGroup(organization: String, id: Int) async throws -> RunnerGroupFacts

    /// Jobs queued at a repository that no runner has taken yet.
    func queuedJobs(at target: RunnerTarget) async throws -> [QueuedJob]

    // For setup's pickers. Defaults: unsupported, and setup falls back to typing.

    /// Accounts the person may serve, organisations first.
    func accounts() async throws -> [AccountChoice]
    /// Every runner group of `organization`.
    func runnerGroups(organization: String) async throws -> [RunnerGroupFacts]
    /// Repositories of `owner` that this access can see.
    func repositories(owner: String) async throws -> [RepositoryChoice]
}

public extension RunnerRegistry {
    func accounts() async throws -> [AccountChoice] { throw HomerunError.refused("Listing accounts is not supported here.") }
    func runnerGroups(organization: String) async throws -> [RunnerGroupFacts] {
        throw HomerunError.refused("Listing runner groups is not supported here.")
    }
    func repositories(owner: String) async throws -> [RepositoryChoice] {
        throw HomerunError.refused("Listing repositories is not supported here.")
    }
}
