import Foundation
import HomerunCore

/// Listens on the agent's Mach service and forwards each call to ``HomerunAgent``. Callers must
/// be signed by the same team (NSXPCConnection.setCodeSigningRequirement).
public final class AgentXPCServer: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let listener: NSXPCListener
    private let exported: Exported
    private let requirement: String?
    private let log: @Sendable (String) -> Void

    public init(agent: HomerunAgent, log: @escaping @Sendable (String) -> Void) {
        listener = NSXPCListener(machServiceName: HomerunPaths.agentLabel)
        exported = Exported(agent: agent)
        requirement = AgentXPC.sameTeamRequirement
        self.log = log
        super.init()
        listener.delegate = self
        if requirement == nil { log("development build without a Team ID: XPC callers are not checked") }
    }

    public func resume() { listener.resume() }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        if let requirement { connection.setCodeSigningRequirement(requirement) }
        connection.exportedInterface = AgentXPC.interface
        connection.exportedObject = exported
        connection.resume()
        return true
    }

    final class Exported: NSObject, AgentXPCProtocol, @unchecked Sendable {
        let agent: HomerunAgent
        init(agent: HomerunAgent) { self.agent = agent }

        private func json<T: Encodable & Sendable>(_ reply: @escaping @Sendable (Data?, String?) -> Void,
                                                   _ work: @escaping @Sendable () async throws -> T) {
            Task {
                do { reply(try AgentXPC.encoder.encode(try await work()), nil) } catch { reply(nil, "\(error)") }
            }
        }

        private func done(_ reply: @escaping @Sendable (String?) -> Void, _ work: @escaping @Sendable () async throws -> Void) {
            Task {
                do { try await work(); reply(nil) } catch { reply("\(error)") }
            }
        }

        func status(reply: @escaping @Sendable (Data?, String?) -> Void) { json(reply) { try await self.agent.status() } }
        func start(reply: @escaping @Sendable (String?) -> Void) { done(reply) { try await self.agent.start() } }
        func stop(drain: Bool, reply: @escaping @Sendable (String?) -> Void) {
            done(reply) { try await self.agent.stop(drain: drain) }
        }
        func configuration(reply: @escaping @Sendable (Data?, String?) -> Void) {
            json(reply) { try await self.agent.configuration() }
        }
        func setConfiguration(_ json: Data, reply: @escaping @Sendable (String?) -> Void) {
            done(reply) {
                try await self.agent.setConfiguration(try AgentXPC.decoder.decode(PoolConfiguration.self, from: json))
            }
        }
        func setToken(_ token: String, reply: @escaping @Sendable (String?) -> Void) {
            done(reply) { try await self.agent.setToken(Redacted(token)) }
        }
        func startServiceSignIn(_ service: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
            json(reply) {
                guard let url = URL(string: service) else { throw HomerunError.invalidConfiguration("not a URL: \(service)") }
                return try await self.agent.startServiceSignIn(service: url)
            }
        }
        func finishServiceSignIn(reply: @escaping @Sendable (String?, String?) -> Void) {
            Task {
                do { reply(try await self.agent.finishServiceSignIn(), nil) } catch { reply(nil, "\(error)") }
            }
        }
        func signOutOfService(reply: @escaping @Sendable (String?) -> Void) {
            done(reply) { try await self.agent.signOutOfService() }
        }
        func systemFacts(reply: @escaping @Sendable (Data?, String?) -> Void) {
            json(reply) { try await self.agent.systemFacts() }
        }
        func logs(runner: String?, lines: Int, reply: @escaping @Sendable (String?, String?) -> Void) {
            Task {
                do { reply(try await self.agent.logs(runner: runner, lines: lines), nil) } catch { reply(nil, "\(error)") }
            }
        }
        func buildImage(_ environment: String, reply: @escaping @Sendable (String?) -> Void) {
            done(reply) { try await self.agent.buildImage(environment: environment) }
        }
        func clearCache(_ environment: String, reply: @escaping @Sendable (String?) -> Void) {
            done(reply) { try await self.agent.clearCache(environment: environment) }
        }
        func cancelImageBuild(_ environment: String, reply: @escaping @Sendable (String?) -> Void) {
            done(reply) { try await self.agent.cancelImageBuild(environment: environment) }
        }
        func accounts(reply: @escaping @Sendable (Data?, String?) -> Void) { json(reply) { try await self.agent.accounts() } }
        func runnerGroups(_ organization: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
            json(reply) { try await self.agent.runnerGroups(organization: organization) }
        }
        func repositories(_ owner: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
            json(reply) { try await self.agent.repositories(owner: owner) }
        }
        func installKernel(reply: @escaping @Sendable (String?) -> Void) {
            done(reply) { try await self.agent.installKernel() }
        }
    }
}
