import Foundation

/// What the CLI (and later the app) asks of homerund. On the Mac this goes over XPC
/// (HomerunMac's `XPCAgentConnection`); tests use a fake. Clients never start VMs or talk to
/// GitHub's runner API themselves.
public protocol AgentConnection: Sendable {
    func status() async throws -> RunnerPoolStatus
    /// Starts serving with the stored configuration.
    func start() async throws
    /// Stops serving. `drain`: wait for running jobs; otherwise stop them.
    func stop(drain: Bool) async throws
    func configuration() async throws -> PoolConfiguration?
    func setConfiguration(_ configuration: PoolConfiguration) async throws
    /// Hands a new token to the agent, which stores it in the Keychain. The CLI keeps no copy.
    func setToken(_ token: Redacted<String>) async throws
    /// Starts GitHub's device flow through a Homerun service. The agent keeps the device code;
    /// the caller shows the user code and opens the verification URI.
    func startServiceSignIn(service: URL) async throws -> ServiceSignIn
    /// Waits until the person approves (or the code expires), then keeps the session in the
    /// Keychain. Returns the GitHub login. The session never leaves the agent.
    func finishServiceSignIn() async throws -> String
    /// Ends the session on the service and forgets it here.
    func signOutOfService() async throws
    func systemFacts() async throws -> SystemFacts
    /// Builds an environment's image again from its recipe, in the background. Progress is in
    /// ``RunnerPoolStatus/builds``; the log is `logs(runner: "build-<environment>")`.
    func buildImage(environment: String) async throws
    /// Cancels a queued or running build. The previous image keeps serving.
    func cancelImageBuild(environment: String) async throws
    /// Downloads the Linux kernel for job VMs if it is missing. Returns when it is in place;
    /// progress is in ``RunnerPoolStatus/kernelProgress``.
    func installKernel() async throws
    /// Setup's pickers, answered with the agent's own GitHub access (the service session or the
    /// token never leave it). Unsupported by older agents: setup falls back to typing.
    func accounts() async throws -> [AccountChoice]
    func runnerGroups(organization: String) async throws -> [RunnerGroupFacts]
    func repositories(owner: String) async throws -> [RepositoryChoice]
    /// Deletes an environment's build cache; its next job starts with an empty one. Sizes are in
    /// ``RunnerPoolStatus/caches``.
    func clearCache(environment: String) async throws
    /// The last `lines` lines of the agent's log, or of one runner's console output.
    func logs(runner: String?, lines: Int) async throws -> String
}

public extension AgentConnection {
    func clearCache(environment: String) async throws { throw HomerunError.refused("This agent has no build caches.") }
    func accounts() async throws -> [AccountChoice] { throw HomerunError.refused("This agent cannot list accounts.") }
    func runnerGroups(organization: String) async throws -> [RunnerGroupFacts] {
        throw HomerunError.refused("This agent cannot list runner groups.")
    }
    func repositories(owner: String) async throws -> [RepositoryChoice] {
        throw HomerunError.refused("This agent cannot list repositories.")
    }
}
