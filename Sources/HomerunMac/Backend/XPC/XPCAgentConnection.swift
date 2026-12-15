import Foundation
import HomerunCore

/// ``AgentConnection`` over XPC to homerund, for the CLI and (later) the app. Checks that the
/// agent is signed by the same team.
public final class XPCAgentConnection: AgentConnection, @unchecked Sendable {
    private let connection: NSXPCConnection

    public init() {
        connection = NSXPCConnection(machServiceName: HomerunPaths.agentLabel, options: [])
        connection.remoteObjectInterface = AgentXPC.interface
        if let requirement = AgentXPC.sameTeamRequirement { connection.setCodeSigningRequirement(requirement) }
        connection.resume()
    }

    deinit { connection.invalidate() }

    public struct AgentError: Error, CustomStringConvertible {
        public let description: String
    }

    /// Calls the agent once; whichever of the reply and the connection error comes first wins.
    fileprivate func call<T: Sendable>(_ body: @escaping (AgentXPCProtocol, @escaping @Sendable (Result<T, any Error>) -> Void) -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let once = Once(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                once.resume(.failure(AgentError(description: "the Homerun agent is not reachable (\(error.localizedDescription))")))
            }
            guard let agent = proxy as? AgentXPCProtocol else {
                once.resume(.failure(AgentError(description: "unexpected XPC proxy")))
                return
            }
            body(agent) { once.resume($0) }
        }
    }

    private func decode<T: Decodable>(_ data: Data?, _ error: String?) -> Result<T, any Error> {
        if let error { return .failure(AgentError(description: error)) }
        guard let data else { return .failure(AgentError(description: "empty reply")) }
        return Result { try AgentXPC.decoder.decode(T.self, from: data) }
    }

    fileprivate func check(_ error: String?) -> Result<Void, any Error> {
        error.map { .failure(AgentError(description: $0)) } ?? .success(())
    }

    public func status() async throws -> RunnerPoolStatus {
        try await call { agent, done in agent.status { done(self.decode($0, $1)) } }
    }
    public func start() async throws { try await call { agent, done in agent.start { done(self.check($0)) } } }
    public func stop(drain: Bool) async throws {
        try await call { agent, done in agent.stop(drain: drain) { done(self.check($0)) } }
    }
    public func configuration() async throws -> PoolConfiguration? {
        try await call { agent, done in agent.configuration { done(self.decode($0, $1)) } }
    }
    public func setConfiguration(_ configuration: PoolConfiguration) async throws {
        let data = try AgentXPC.encoder.encode(configuration)
        try await call { agent, done in agent.setConfiguration(data) { done(self.check($0)) } }
    }
    public func setToken(_ token: Redacted<String>) async throws {
        try await call { agent, done in agent.setToken(token.value) { done(self.check($0)) } }
    }
    public func startServiceSignIn(service: URL) async throws -> ServiceSignIn {
        try await call { agent, done in agent.startServiceSignIn(service.absoluteString) { done(self.decode($0, $1)) } }
    }
    public func finishServiceSignIn() async throws -> String {
        try await call { agent, done in
            agent.finishServiceSignIn { login, error in
                done(error.map { .failure(AgentError(description: $0)) } ?? .success(login ?? ""))
            }
        }
    }
    public func signOutOfService() async throws {
        try await call { agent, done in agent.signOutOfService { done(self.check($0)) } }
    }
    public func systemFacts() async throws -> SystemFacts {
        try await call { agent, done in agent.systemFacts { done(self.decode($0, $1)) } }
    }
    public func logs(runner: String?, lines: Int) async throws -> String {
        try await call { agent, done in
            agent.logs(runner: runner, lines: lines) { text, error in
                done(error.map { .failure(AgentError(description: $0)) } ?? .success(text ?? ""))
            }
        }
    }
}

extension XPCAgentConnection {
    public func buildImage(environment: String) async throws {
        try await call { agent, done in agent.buildImage(environment) { done(self.check($0)) } }
    }
    public func cancelImageBuild(environment: String) async throws {
        try await call { agent, done in agent.cancelImageBuild(environment) { done(self.check($0)) } }
    }
    public func installKernel() async throws {
        try await call { agent, done in agent.installKernel { done(self.check($0)) } }
    }
}

/// Resumes a continuation at most once.
private final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, any Error>?
    init(_ c: CheckedContinuation<T, any Error>) { continuation = c }
    func resume(_ result: Result<T, any Error>) {
        let c: CheckedContinuation<T, any Error>? = lock.withLock { defer { continuation = nil }; return continuation }
        c?.resume(with: result)
    }
}
