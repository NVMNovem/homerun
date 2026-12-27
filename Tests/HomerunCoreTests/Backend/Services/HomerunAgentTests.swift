import Foundation
import Testing
@testable import HomerunCore

final class MemoryCredentials: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?
    private var session: String?
    init(token: String? = nil) { stored = token }
    func token() throws -> Redacted<String>? { lock.withLock { stored.map(Redacted.init) } }
    func setToken(_ token: Redacted<String>?) throws { lock.withLock { stored = token?.value } }
    func serviceSession() throws -> Redacted<String>? { lock.withLock { session.map(Redacted.init) } }
    func setServiceSession(_ session: Redacted<String>?) throws { lock.withLock { self.session = session?.value } }
}

@Suite struct HomerunAgentTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-agent-\(UUID())")
    let registry = FakeRegistry(), host = FakeHost()

    var accountFile: ServiceAccountFile { ServiceAccountFile(url: dir.appendingPathComponent("service.json")) }

    final class AwakeLog: @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [Bool] = []
        func add(_ on: Bool) { lock.withLock { _calls.append(on) } }
        var calls: [Bool] { lock.withLock { _calls } }
    }

    func agent(credentials: MemoryCredentials = MemoryCredentials(token: "github_pat_x"),
               transport: RecordingTransport = RecordingTransport { _ in json(500, "") },
               awake: AwakeLog? = nil) -> HomerunAgent {
        let registry = registry
        return HomerunAgent(.init(
            configurationFile: ConfigurationFile(url: dir.appendingPathComponent("config.json")),
            credentials: credentials, host: host, budget: MemoryBudget(installedBytes: 16 * gib), machineID: "m",
            makeRegistry: { _, _, _ in registry }, facts: { SystemFacts() },
            readLog: { runner, n in "\(runner ?? "agent"):\(n)" },
            serviceAccountFile: accountFile, transport: transport,
            sleep: { _ in try await Task.sleep(for: .milliseconds(5)) },
            keepAwake: { awake?.add($0) }))
    }

    @Test func powerPausesTheRunningPoolAndKeepsTheMacAwakeOnlyWhileServingOnAC() async throws {
        let awake = AwakeLog()
        let a = agent(awake: awake)
        try await a.setConfiguration(configuration)
        await a.powerChanged(PowerState(onBattery: true))       // before serving: remembered
        try await a.start()
        #expect(try await a.status().paused?.contains("battery") == true)
        #expect(awake.calls.isEmpty)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await host.machines.isEmpty)
        await a.powerChanged(PowerState(onBattery: false))
        #expect(try await a.status().paused == nil)
        #expect(awake.calls == [true])
        #expect(await eventually { await host.machines.count == 1 })
        await a.powerChanged(PowerState(thermal: .serious))
        #expect(awake.calls == [true, false])
        #expect(await eventually { await host.machines.allSatisfy { $0.stops >= 1 } })
        await a.powerChanged(PowerState())
        try await a.stop(drain: false)
        #expect(await eventually { awake.calls == [true, false, true, false] })
    }

    @Test func theBatterySettingAppliesAtOnceWithoutARestart() async throws {
        let awake = AwakeLog()
        let a = agent(awake: awake)
        var changed = configuration
        try await a.setConfiguration(changed)
        await a.powerChanged(PowerState(onBattery: true, batteryPercent: 60))
        try await a.start()
        #expect(try await a.status().paused != nil)
        changed.servesOnBattery = true
        try await a.setConfiguration(changed)
        #expect(try await a.status().paused == nil)
        #expect(try await a.systemFacts().servesOnBattery == true)
        #expect(awake.calls == [true])
        #expect(await eventually { await host.machines.count == 1 })
        await a.powerChanged(PowerState(onBattery: true, batteryPercent: 19))
        #expect(try await a.status().paused?.contains("below 20%") == true)
        await a.powerChanged(PowerState(onBattery: true, batteryPercent: 50))
        #expect(try await a.status().paused == nil)
        changed.servesOnBattery = nil
        try await a.setConfiguration(changed)
        #expect(try await a.status().paused?.contains("plugged in") == true)
        // A restart would have released and taken the keep-awake once more.
        #expect(awake.calls == [true, false, true, false])
        try await a.stop(drain: false)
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

    // MARK: Service sign-in

    /// The service's device flow: pending once, then complete.
    static func deviceFlow(polls: [HTTPResponse]) -> RecordingTransport {
        let remaining = Remaining(polls)
        return RecordingTransport { request in
            switch (request.method, request.url.path) {
            case ("POST", "/v1/device/start"):
                return json(200, #"{"device_code":"DEVICE","user_code":"ABCD-1234","verification_uri":"https://github.com/login/device","expires_in":900,"interval":1}"#)
            case ("POST", "/v1/device/poll"): return remaining.next()
            case ("DELETE", "/v1/session"): return json(204, "")
            default: return json(404, "")
            }
        }
    }

    final class Remaining: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [HTTPResponse]
        init(_ items: [HTTPResponse]) { self.items = items }
        func next() -> HTTPResponse { lock.withLock { items.count > 1 ? items.removeFirst() : items[0] } }
    }

    static let complete = json(201, #"{"status":"complete","login":"vdkdamian","session":"hrs_SECRET"}"#)
    static let pending = json(200, #"{"status":"pending"}"#)

    @Test func signInKeepsTheSessionInTheKeychainAndNeverReturnsIt() async throws {
        let creds = MemoryCredentials()
        let transport = Self.deviceFlow(polls: [Self.pending, json(200, #"{"status":"slow_down","interval":2}"#), Self.complete])
        let a = agent(credentials: creds, transport: transport)
        let service = URL(string: "https://homerun.example.com")!
        let signIn = try await a.startServiceSignIn(service: service)
        #expect(signIn.userCode == "ABCD-1234")
        #expect(signIn.verificationURI.absoluteString == "https://github.com/login/device")
        #expect(!"\(signIn)".contains("DEVICE"))
        #expect(try await a.finishServiceSignIn() == "vdkdamian")
        #expect(try creds.serviceSession()?.value == "hrs_SECRET")
        #expect(try accountFile.load() == ServiceAccount(service: service, login: "vdkdamian"))
        let perms = try FileManager.default.attributesOfItem(atPath: accountFile.url.path)[.posixPermissions] as? NSNumber
        #expect(perms?.intValue == 0o600)
        let polls = transport.requests.filter { $0.url.path == "/v1/device/poll" }
        #expect(polls.count == 3)
        #expect(polls[0].bodyJSON["device_code"] as? String == "DEVICE")
        #expect(polls[0].bodyJSON["machine"] as? String == "m")
        let facts = try await a.systemFacts()
        #expect(facts.credential == .service)
        #expect(facts.serviceAccount?.login == "vdkdamian")
        #expect(!String(decoding: try JSONEncoder().encode(facts), as: UTF8.self).contains("hrs_SECRET"))
    }

    @Test func aServedPoolSwitchesToTheServiceAfterSignIn() async throws {
        let sources = SourceLog()
        let registry = registry
        let a = HomerunAgent(.init(
            configurationFile: ConfigurationFile(url: dir.appendingPathComponent("config.json")),
            credentials: MemoryCredentials(token: "github_pat_x"), host: host, budget: MemoryBudget(installedBytes: 16 * gib),
            machineID: "m", makeRegistry: { source, _, _ in sources.add(source); return registry },
            facts: { SystemFacts() }, readLog: { _, _ in "" },
            serviceAccountFile: accountFile, transport: Self.deviceFlow(polls: [Self.complete]),
            sleep: { _ in try await Task.sleep(for: .milliseconds(5)) }))
        try await a.setConfiguration(configuration)
        try await a.start()
        let service = URL(string: "https://homerun.example.com")!
        _ = try await a.startServiceSignIn(service: service)
        _ = try await a.finishServiceSignIn()
        #expect(sources.all == [.token, .service(service)])
        try await a.signOutOfService()
        #expect(sources.all == [.token, .service(service), .token])
        #expect(try accountFile.load() == nil)
        try await a.stop(drain: false)
    }

    final class SourceLog: @unchecked Sendable {
        private let lock = NSLock()
        private var sources: [RunnerSource] = []
        func add(_ s: RunnerSource) { lock.withLock { sources.append(s) } }
        var all: [RunnerSource] { lock.withLock { sources } }
    }

    @Test func signOutForgetsTheSessionAndTellsTheService() async throws {
        let creds = MemoryCredentials()
        let transport = Self.deviceFlow(polls: [Self.complete])
        let a = agent(credentials: creds, transport: transport)
        _ = try await a.startServiceSignIn(service: URL(string: "https://homerun.example.com")!)
        _ = try await a.finishServiceSignIn()
        try await a.signOutOfService()
        #expect(try creds.serviceSession() == nil)
        #expect(try accountFile.load() == nil)
        let delete = try #require(transport.requests.first { $0.method == "DELETE" })
        #expect(delete.headers["Authorization"] == "Bearer hrs_SECRET")
        #expect(try await a.systemFacts().credential == .none)
    }

    @Test func aCancelledOrExpiredSignInStoresNothing() async throws {
        for status in [403, 410] {
            let creds = MemoryCredentials()
            let a = agent(credentials: creds, transport: Self.deviceFlow(polls: [json(status, #"{"reason":"x"}"#)]))
            _ = try await a.startServiceSignIn(service: URL(string: "https://homerun.example.com")!)
            await #expect(throws: HomerunError.self) { try await a.finishServiceSignIn() }
            #expect(try creds.serviceSession() == nil)
            #expect(try accountFile.load() == nil)
            // Nothing pending afterwards.
            await #expect(throws: HomerunError.self) { try await a.finishServiceSignIn() }
        }
    }

    @Test func aSessionNeverTravelsInTheClear() async {
        let a = agent()
        for address in ["http://homerun.example.com", "ftp://x", "https://"] {
            await #expect(throws: HomerunError.self) { try await a.startServiceSignIn(service: URL(string: address)!) }
        }
    }

    @Test func logsRefusePathsAsRunnerNames() async throws {
        let a = agent()
        #expect(try await a.logs(runner: nil, lines: 5) == "agent:5")
        await #expect(throws: HomerunError.self) { try await a.logs(runner: "../../etc/passwd", lines: 5) }
    }
}
