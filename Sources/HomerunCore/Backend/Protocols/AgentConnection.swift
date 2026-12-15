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
    /// The last `lines` lines of the agent's log, or of one runner's console output.
    func logs(runner: String?, lines: Int) async throws -> String
}
