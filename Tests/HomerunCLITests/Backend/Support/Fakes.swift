import Foundation
import HomerunCore
@testable import HomerunCLI

actor FakeAgent: AgentConnection {
    var current = RunnerPoolStatus()
    var stored: PoolConfiguration?
    var facts = SystemFacts(credential: .none)
    private(set) var tokens: [String] = []
    private(set) var started = 0
    private(set) var stops: [Bool] = []
    var reachable = true

    func setReachable(_ r: Bool) { reachable = r }
    func setFacts(_ f: SystemFacts) { facts = f }
    func setStatus(_ s: RunnerPoolStatus) { current = s }

    struct Unreachable: Error {}
    func status() async throws -> RunnerPoolStatus { guard reachable else { throw Unreachable() }; return current }
    func start() async throws { started += 1 }
    /// Stopping waits this long, as for a running job.
    var stopDelay: Duration = .zero
    func setStopDelay(_ d: Duration) { stopDelay = d }
    func stop(drain: Bool) async throws {
        stops.append(drain)
        try await Task.sleep(for: stopDelay)
    }
    func configuration() async throws -> PoolConfiguration? { stored }
    func setConfiguration(_ configuration: PoolConfiguration) async throws { stored = configuration }
    func setToken(_ token: Redacted<String>) async throws { tokens.append(token.value) }
    private(set) var signInServices: [URL] = []
    private(set) var signOuts = 0
    var signInError: String?
    func setSignInError(_ e: String?) { signInError = e }
    func setStored(_ c: PoolConfiguration?) { stored = c }
    func startServiceSignIn(service: URL) async throws -> ServiceSignIn {
        signInServices.append(service)
        return ServiceSignIn(service: service, userCode: "ABCD-1234", verificationURI: URL(string: "https://github.com/login/device")!,
                             expiresAt: Date().addingTimeInterval(900))
    }
    func finishServiceSignIn() async throws -> String {
        if let signInError { throw HomerunError.refused(signInError) }
        return "vdkdamian"
    }
    func signOutOfService() async throws { signOuts += 1 }
    /// The next this many calls to systemFacts fail, as while launchd is still starting the agent.
    var startingCalls = 0
    func setStartingCalls(_ n: Int) { startingCalls = n }
    func systemFacts() async throws -> SystemFacts {
        if startingCalls > 0 { startingCalls -= 1; throw Unreachable() }
        guard reachable else { throw Unreachable() }
        return facts
    }
    var logText: String?
    func setLogText(_ t: String?) { logText = t }
    func logs(runner: String?, lines: Int) async throws -> String { logText ?? "log \(runner ?? "agent") \(lines)" }
    private(set) var builds: [String] = []
    func buildImage(environment: String) async throws { builds.append(environment) }
    /// What GitHub access lists; nil: it cannot list anything.
    var repositoryChoices: [RepositoryChoice]?
    func setRepositoryChoices(_ r: [RepositoryChoice]?) { repositoryChoices = r }
    func repositories(owner: String) async throws -> [RepositoryChoice] {
        guard let repositoryChoices else { throw HomerunError.noCredentials }
        return repositoryChoices.filter { $0.fullName.hasPrefix(owner + "/") }
    }
    func cancelImageBuild(environment: String) async throws {}
    func installKernel() async throws {}
}

final class FakeService: AgentService, @unchecked Sendable {
    var isRegistered = false
    var registrations = 0
    func register() throws { isRegistered = true; registrations += 1 }
    func unregister() throws { isRegistered = false }
    var loginItemsOpened = 0
    func openLoginItems() { loginItemsOpened += 1 }
}

final class BufferOutput: OutputSink, @unchecked Sendable {
    private let lock = NSLock()
    private var out: [String] = [], err: [String] = []
    func line(_ text: String) { lock.withLock { out.append(text) } }
    func error(_ text: String) { lock.withLock { err.append(text) } }
    var lines: [String] { lock.withLock { out } }
    var errors: [String] { lock.withLock { err } }
    var text: String { lines.joined(separator: "\n") }
}

struct FixedSecret: SecretReader {
    let value: String?
    func readSecret(prompt: String) -> String? { value }
}
