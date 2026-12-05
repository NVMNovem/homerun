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
    func systemFacts() async throws -> SystemFacts
    /// The last `lines` lines of the agent's log, or of one runner's console output.
    func logs(runner: String?, lines: Int) async throws -> String
}
