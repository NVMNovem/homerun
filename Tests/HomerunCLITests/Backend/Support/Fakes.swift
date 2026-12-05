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
    func stop(drain: Bool) async throws { stops.append(drain) }
    func configuration() async throws -> PoolConfiguration? { stored }
    func setConfiguration(_ configuration: PoolConfiguration) async throws { stored = configuration }
    func setToken(_ token: Redacted<String>) async throws { tokens.append(token.value) }
    func systemFacts() async throws -> SystemFacts { guard reachable else { throw Unreachable() }; return facts }
    func logs(runner: String?, lines: Int) async throws -> String { "log \(runner ?? "agent") \(lines)" }
}

final class FakeService: AgentService, @unchecked Sendable {
    var isRegistered = false
    var registrations = 0
    func register() throws { isRegistered = true; registrations += 1 }
    func unregister() throws { isRegistered = false }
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
