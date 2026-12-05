import Foundation
import Testing
@testable import HomerunCore

final class MemoryCredentials: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?
    var session: String?
    init(token: String? = nil) { stored = token }
    func token() throws -> Redacted<String>? { lock.withLock { stored.map(Redacted.init) } }
    func setToken(_ token: Redacted<String>?) throws { lock.withLock { stored = token?.value } }
    func serviceSession() throws -> Redacted<String>? { session.map(Redacted.init) }
}

@Suite struct HomerunAgentTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-agent-\(UUID())")
    let registry = FakeRegistry(), host = FakeHost()

    func agent(credentials: MemoryCredentials = MemoryCredentials(token: "github_pat_x")) -> HomerunAgent {
        let registry = registry
        return HomerunAgent(.init(
            configurationFile: ConfigurationFile(url: dir.appendingPathComponent("config.json")),
            credentials: credentials, host: host, budget: MemoryBudget(installedBytes: 16 * gib), machineID: "m",
            makeRegistry: { _, _, _ in registry }, facts: { SystemFacts() },
            readLog: { runner, n in "\(runner ?? "agent"):\(n)" },
            sleep: { _ in try await Task.sleep(for: .milliseconds(5)) }))
    }

    var configuration: PoolConfiguration {
        PoolConfiguration(scope: .organization(name: "o", runnerGroupID: 3), environments: [environment()])
    }

    @Test func startWithoutSetupSaysWhatToDo() async throws {
        let a = agent()
        await #expect(throws: HomerunError.self) { try await a.start() }
        #expect(try await a.status().problem?.contains("homerun setup") == true)
    }

    @Test func startWithoutCredentialsRefuses() async throws {
        let a = agent(credentials: MemoryCredentials())
        try await a.setConfiguration(configuration)
        await #expect(throws: HomerunError.self) { try await a.start() }
    }

    @Test func servesStopsAndKeepsTheConfigurationPrivate() async throws {
        let a = agent()
        try await a.setConfiguration(configuration)
        let perms = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("config.json").path)[.posixPermissions] as? NSNumber
        #expect(perms?.intValue == 0o600)
        try await a.start()
        try await a.start()   // twice is fine
        #expect(await eventually { await host.machines.count == 1 })
        #expect(try await a.status().serving)
        try await a.stop(drain: false)
        #expect(try await a.status().serving == false)
        #expect(await host.machines.allSatisfy { $0.stops >= 1 })
    }

    @Test func anInvalidConfigurationIsRefused() async {
        let a = agent()
        await #expect(throws: HomerunError.self) {
            try await a.setConfiguration(PoolConfiguration(scope: .repositories(["nope"]), environments: [environment()]))
        }
        await #expect(throws: HomerunError.self) {
            try await a.setConfiguration(PoolConfiguration(scope: .repositories(["a/b"]), environments: []))
        }
    }

    @Test func factsReportCredentialAndImages() async throws {
        let creds = MemoryCredentials()
        let a = agent(credentials: creds)
        #expect(try await a.systemFacts().credential == .none)
        try await a.setToken(Redacted("github_pat_y"))
        try await a.setConfiguration(configuration)
        let facts = try await a.systemFacts()
        #expect(facts.credential == .token)
        #expect(facts.environments == ["default": false])
        #expect(facts.configurationProblem == nil)
        #expect(try creds.token()?.value == "github_pat_y")
    }

    @Test func logsRefusePathsAsRunnerNames() async throws {
        let a = agent()
        #expect(try await a.logs(runner: nil, lines: 5) == "agent:5")
        await #expect(throws: HomerunError.self) { try await a.logs(runner: "../../etc/passwd", lines: 5) }
    }
}
