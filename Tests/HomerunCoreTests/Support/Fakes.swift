import Foundation
@testable import HomerunCore

actor FakeRegistry: RunnerRegistry {
    private(set) var registered: [(target: RunnerTarget, name: String, labels: [String], allowPublic: Bool)] = []
    private(set) var removed: [Int] = []
    private(set) var variables: [String] = []
    private(set) var variableWrites: [(target: RunnerTarget, name: String, value: String)] = []
    var variableError: (any Error)?
    func setVariableError(_ error: (any Error)?) { variableError = error }
    func values(of name: String) -> [String] { variableWrites.filter { $0.name == name }.map(\.value) }
    var listed: [RunnerTarget: [RegisteredRunner]] = [:]
    var queued: [RunnerTarget: [QueuedJob]] = [:]
    var repositories: [String: RepositoryFacts] = [:]
    var group = RunnerGroupFacts(id: 7, name: "Homerun", allowsPublicRepositories: false)
    var busyOnGitHub = false
    private var nextID = 1

    func setQueued(_ jobs: [QueuedJob], at target: RunnerTarget) { queued[target] = jobs }
    func setListed(_ runners: [RegisteredRunner], at target: RunnerTarget) { listed[target] = runners }
    func setRepository(_ facts: RepositoryFacts) { repositories[facts.fullName.lowercased()] = facts }
    func setGroup(_ facts: RunnerGroupFacts) { group = facts }
    func setBusyOnGitHub(_ busy: Bool) { busyOnGitHub = busy }
    var registeredNames: [String] { registered.map(\.name) }

    func registerJITRunner(at target: RunnerTarget, name: String, labels: [String], runnerGroupID: Int,
                           allowPublicRepository: Bool) async throws -> JITRunner {
        registered.append((target, name, labels, allowPublicRepository))
        defer { nextID += 1 }
        return JITRunner(id: nextID, name: name, target: target, encodedConfiguration: Redacted("jit-\(nextID)"))
    }
    func runner(at target: RunnerTarget, id: Int) async throws -> RegisteredRunner? {
        RegisteredRunner(id: id, name: "r\(id)", busy: busyOnGitHub)
    }
    func runners(at target: RunnerTarget) async throws -> [RegisteredRunner] { listed[target] ?? [] }
    func remove(at target: RunnerTarget, runnerID: Int) async throws { removed.append(runnerID) }
    func setVariable(at target: RunnerTarget, name: String, value: String) async throws {
        if let variableError { throw variableError }
        variableWrites.append((target, name, value))
        if name != HeartbeatVariable.defaultName { variables.append(value) }
    }
    func repository(owner: String, name: String) async throws -> RepositoryFacts {
        repositories["\(owner)/\(name)".lowercased()] ?? RepositoryFacts(fullName: "\(owner)/\(name)", visibility: .private)
    }
    func runnerGroup(organization: String, id: Int) async throws -> RunnerGroupFacts { group }
    func queuedJobs(at target: RunnerTarget) async throws -> [QueuedJob] { queued[target] ?? [] }
}

/// Machines the test drives: it decides when a runner listens, starts a job and exits.
actor FakeHost: VirtualMachineHost {
    private(set) var machines: [FakeMachine] = []
    private(set) var jitConfigs: [String] = []
    private(set) var startedEnvironments: [RunnerEnvironment] = []
    var leftovers = 0
    var startError: (any Error)?

    func setStartError(_ error: (any Error)?) { startError = error }
    func setLeftovers(_ n: Int) { leftovers = n }

    func start(name: String, environment: RunnerEnvironment, jitConfig: Redacted<String>,
               onEvent: @escaping @Sendable (MachineEvent) -> Void) async throws -> any RunningMachine {
        if let startError { throw startError }
        jitConfigs.append(jitConfig.value)
        startedEnvironments.append(environment)
        let machine = FakeMachine(name: name, environment: environment.name, onEvent: onEvent)
        machines.append(machine)
        return machine
    }

    func removeLeftovers() async -> Int { defer { leftovers = 0 }; return leftovers }

    var running: [FakeMachine] { machines.filter { !$0.hasExited } }
}

final class FakeMachine: RunningMachine, @unchecked Sendable {
    let name: String
    let environment: String
    private let onEvent: @Sendable (MachineEvent) -> Void
    private let lock = NSLock()
    private var exited = false
    private var waiters: [CheckedContinuation<Int32, Never>] = []
    private var stopCount = 0

    init(name: String, environment: String, onEvent: @escaping @Sendable (MachineEvent) -> Void) {
        self.name = name
        self.environment = environment
        self.onEvent = onEvent
    }

    var stops: Int { lock.withLock { stopCount } }
    var hasExited: Bool { lock.withLock { exited } }

    func listen() { onEvent(.listening) }
    func runJob() { onEvent(.jobStarted("build")) }
    func send(_ event: MachineEvent) { onEvent(event) }

    /// The job finished and the runner exited.
    func finish() {
        let pending: [CheckedContinuation<Int32, Never>] = lock.withLock {
            exited = true
            defer { waiters = [] }
            return waiters
        }
        pending.forEach { $0.resume(returning: 0) }
    }

    func waitUntilExit() async -> Int32 {
        await withCheckedContinuation { c in
            lock.lock()
            if exited { lock.unlock(); c.resume(returning: 0) } else { waiters.append(c); lock.unlock() }
        }
    }

    func stop() async { lock.withLock { stopCount += 1 }; finish() }
}

/// Polls `condition` for up to five seconds.
func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
    for _ in 0..<500 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

let gib = UInt64.gibibyte

func environment(_ name: String = "default", memory: UInt64 = 8 * .gibibyte, isDefault: Bool = true) -> RunnerEnvironment {
    RunnerEnvironment(name: name, rootfs: "/images/\(name).ext4", cpus: 4, memoryBytes: memory, isDefault: isDefault)
}

func macEnvironment(_ name: String = "macos", memory: UInt64 = 8 * .gibibyte) -> RunnerEnvironment {
    RunnerEnvironment(name: name, os: .macOS, rootfs: "/images/\(name).macvm", cpus: 4, memoryBytes: memory, isDefault: false)
}
