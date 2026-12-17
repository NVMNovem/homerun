import Foundation
import Testing
@testable import HomerunCore

@Suite struct RunnerPoolTests {
    func pool(_ scope: RunnerScope, _ envs: [RunnerEnvironment] = [environment()], memory: UInt64 = 16,
              registry: FakeRegistry, host: FakeHost, fallback: FallbackVariable? = nil,
              heartbeat: HeartbeatVariable? = nil, idleRecycle: Int = 3600, collect: StatusLog? = nil, publicOverrides: [String] = []) -> RunnerPool {
        RunnerPool(configuration: PoolConfiguration(scope: scope, environments: envs, idleRecycleSeconds: idleRecycle,
                                                    pollSeconds: 1, publicRepositoryOverrides: publicOverrides,
                                                    fallbackVariable: fallback, heartbeatVariable: heartbeat),
                   registry: registry, host: host, budget: MemoryBudget(installedBytes: memory * gib),
                   machineID: "mac1", sleep: { _ in try await Task.sleep(for: .milliseconds(5)) },
                   onStatus: { collect?.add($0) })
    }

    final class StatusLog: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [RunnerPoolStatus] = []
        func add(_ s: RunnerPoolStatus) { lock.withLock { all.append(s) } }
        var last: RunnerPoolStatus? { lock.withLock { all.last } }
        var problems: [String] { lock.withLock { all.compactMap(\.problem) } }
    }

    static let org = RunnerScope.organization(name: "NVMNovem", runnerGroupID: 7)

    // MARK: Warm (organisation)

    @Test func keepsOneWarmRunnerAndReplacesItAfterItsJob() async {
        let registry = FakeRegistry(), host = FakeHost()
        let task = Task { await pool(Self.org, registry: registry, host: host).run() }
        #expect(await eventually { await host.machines.count == 1 })
        let first = await host.machines[0]
        first.listen(); first.runJob(); first.finish()
        #expect(await eventually { await host.machines.count == 2 })
        #expect(await eventually { await registry.removed == [1] })
        #expect(await host.jitConfigs == ["jit-1", "jit-2"])
        let reg = await registry.registered[0]
        #expect(reg.target == .organization("NVMNovem"))
        #expect(reg.labels == ["self-hosted", "Linux", "ARM64", "homerun", "homerun-default"])
        #expect(reg.name.hasPrefix("homerun-mac1-"))
        task.cancel(); await task.value
    }

    @Test func aBusyRunnerGetsAnIdleSuccessorOnlyIfItFits() async {
        // 24 GB: budget 18 GB, so a second 8 GB runner fits next to a busy one.
        let registry = FakeRegistry(), host = FakeHost()
        let big = Task { await pool(Self.org, memory: 24, registry: registry, host: host).run() }
        #expect(await eventually { await host.machines.count == 1 })
        await host.machines[0].runJob()
        #expect(await eventually { await host.machines.count == 2 })
        big.cancel(); await big.value

        // 16 GB: budget 10 GB, so nothing more starts until the job ends.
        let r2 = FakeRegistry(), h2 = FakeHost()
        let small = Task { await pool(Self.org, memory: 16, registry: r2, host: h2).run() }
        #expect(await eventually { await h2.machines.count == 1 })
        await h2.machines[0].runJob()
        try? await Task.sleep(for: .milliseconds(150))
        #expect(await h2.machines.count == 1)
        await h2.machines[0].finish()
        #expect(await eventually { await h2.machines.count == 2 })
        small.cancel(); await small.value
    }

    @Test func drainStopsIdleRunnersThatNoLongerFitButNeverABusyOne() async {
        // Two environments on 16 GB: both idle runners start (idle VMs do not count), then one
        // turns busy and the other no longer fits.
        let envs = [environment("default"), environment("lean", isDefault: false)]
        let registry = FakeRegistry(), host = FakeHost()
        let task = Task { await pool(Self.org, envs, registry: registry, host: host).run() }
        #expect(await eventually { await host.machines.count == 2 })
        let machines = await host.machines
        let busy = machines[0], idle = machines[1]
        busy.runJob()
        #expect(await eventually { idle.stops >= 1 })
        #expect(busy.stops == 0)
        task.cancel(); await task.value
    }

    @Test func anIdleRunnerIsRecycledButABusyOneIsNot() async {
        let registry = FakeRegistry(), host = FakeHost()
        await registry.setBusyOnGitHub(true)
        let task = Task { await pool(Self.org, registry: registry, host: host, idleRecycle: 0).run() }
        #expect(await eventually { await host.machines.count == 1 })
        let first = await host.machines[0]
        first.listen()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(first.stops == 0)                     // GitHub says busy: left alone
        await registry.setBusyOnGitHub(false)
        #expect(await eventually { first.stops >= 1 })   // idle: replaced
        #expect(await eventually { await host.machines.count >= 2 })
        task.cancel(); await task.value
    }

    @Test func aGroupThatAllowsPublicRepositoriesRegistersNothing() async {
        let registry = FakeRegistry(), host = FakeHost(), log = StatusLog()
        await registry.setGroup(RunnerGroupFacts(id: 7, name: "Default", allowsPublicRepositories: true))
        let task = Task { await pool(Self.org, registry: registry, host: host, collect: log).run() }
        #expect(await eventually { log.problems.contains { $0.contains("allows public repositories") } })
        #expect(await registry.registered.isEmpty)
        task.cancel(); await task.value
    }

    @Test func anOverriddenPublicRepositoryTellsTheRegistry() async {
        let registry = FakeRegistry(), host = FakeHost()
        let oss = RunnerTarget.repository(owner: "vdk", name: "oss"), app = RunnerTarget.repository(owner: "vdk", name: "app")
        await registry.setRepository(RepositoryFacts(fullName: "vdk/oss", visibility: .public))
        await registry.setQueued([QueuedJob(id: 1, runID: 1, labels: ["self-hosted"], target: oss)], at: oss)
        await registry.setQueued([QueuedJob(id: 2, runID: 2, labels: ["self-hosted"], target: app)], at: app)
        let task = Task {
            await pool(.repositories(["vdk/oss", "vdk/app"]), memory: 32, registry: registry, host: host,
                       publicOverrides: ["VDK/OSS"]).run()
        }
        #expect(await eventually { await registry.registered.count == 2 })
        let registered = await registry.registered
        #expect(registered.first { $0.target == oss }?.allowPublic == true)
        #expect(registered.first { $0.target == app }?.allowPublic == false)
        task.cancel(); await task.value
    }

    @Test func aFailedStartRemovesTheRunnerAndShowsWhy() async {
        let registry = FakeRegistry(), host = FakeHost(), log = StatusLog()
        await host.setStartError(HomerunError.host("no kernel"))
        let task = Task { await pool(Self.org, registry: registry, host: host, collect: log).run() }
        #expect(await eventually { await registry.removed.contains(1) })
        #expect(await eventually { log.problems.contains { $0.contains("no kernel") } })
        task.cancel(); await task.value
    }

    @Test func theVariableFlipsOnlyOnceARunnerListensAndBackOnStop() async {
        let registry = FakeRegistry(), host = FakeHost()
        let task = Task { await pool(Self.org, registry: registry, host: host, fallback: FallbackVariable()).run() }
        #expect(await eventually { await host.machines.count == 1 })
        #expect(await registry.variables == ["ubuntu-24.04"])      // reconcile's reset only
        await host.machines[0].listen()
        #expect(await eventually { await registry.variables == ["ubuntu-24.04", "homerun"] })
        task.cancel(); await task.value
        #expect(await registry.variables == ["ubuntu-24.04", "homerun", "ubuntu-24.04"])
        // Nothing is left registered or running after a clean stop.
        #expect(await registry.removed.count == (await registry.registered.count))
        #expect(await host.machines.allSatisfy { $0.stops >= 1 })
    }

    // MARK: Heartbeat (token path)

    @Test func theHeartbeatStartsOnceARunnerListensAndSaysStoppedAtTheEnd() async {
        let registry = FakeRegistry(), host = FakeHost()
        let task = Task { await pool(Self.org, registry: registry, host: host, heartbeat: HeartbeatVariable()).run() }
        #expect(await eventually { await host.machines.count == 1 })
        #expect(await registry.values(of: "HOMERUN_HEARTBEAT").isEmpty)
        await host.machines[0].listen()
        #expect(await eventually { await registry.values(of: "HOMERUN_HEARTBEAT").count >= 2 })
        let first = Heartbeat.parse(await registry.values(of: "HOMERUN_HEARTBEAT")[0])
        #expect(first?.os == ["linux"])
        #expect(await registry.variableWrites.allSatisfy { $0.target == .organization("NVMNovem") })
        task.cancel(); await task.value
        #expect(Heartbeat.parse(await registry.values(of: "HOMERUN_HEARTBEAT").last)?.os == [])
        // The routing variable is untouched when only the heartbeat is on.
        #expect(await registry.variables.isEmpty)
    }

    @Test func drainingSaysStoppedAtOnceWhileTheBusyJobFinishes() async {
        let registry = FakeRegistry(), host = FakeHost()
        let pool = pool(Self.org, registry: registry, host: host, heartbeat: HeartbeatVariable())
        let task = Task { await pool.run() }
        #expect(await eventually { await host.machines.count == 1 })
        let machine = await host.machines[0]
        machine.listen(); machine.runJob()
        #expect(await eventually { await registry.values(of: "HOMERUN_HEARTBEAT").count >= 1 })
        await pool.drain()
        #expect(await eventually { Heartbeat.parse(await registry.values(of: "HOMERUN_HEARTBEAT").last)?.os == [] })
        machine.finish()
        await task.value
        #expect(Heartbeat.parse(await registry.values(of: "HOMERUN_HEARTBEAT").last)?.os == [])
    }

    @Test func noHeartbeatWhenItIsNotTurnedOn() async {
        let registry = FakeRegistry(), host = FakeHost()
        let task = Task { await pool(Self.org, registry: registry, host: host).run() }
        #expect(await eventually { await host.machines.count == 1 })
        await host.machines[0].listen()
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel(); await task.value
        #expect(await registry.values(of: "HOMERUN_HEARTBEAT").isEmpty)
    }

    // MARK: Disk

    @Test func aFullDiskStartsNoJobAndSaysWhy() async {
        let registry = FakeRegistry(), host = FakeHost(), log = StatusLog()
        let pool = RunnerPool(configuration: PoolConfiguration(scope: Self.org, environments: [environment()]),
                              registry: registry, host: host, budget: MemoryBudget(installedBytes: 16 * gib), machineID: "mac1",
                              sleep: { _ in try await Task.sleep(for: .milliseconds(5)) },
                              onStatus: { log.add($0) }, freeDiskBytes: { 4 * gib })
        let task = Task { await pool.run() }
        #expect(await eventually { log.problems.contains { $0.contains("disk space") } })
        #expect(await host.machines.isEmpty)
        #expect(await registry.registered.isEmpty)
        task.cancel(); await task.value
    }

    // MARK: Power and heat (pause)

    @Test func pausingStopsIdleRunnersLetsTheBusyOneFinishAndSaysAway() async {
        let registry = FakeRegistry(), host = FakeHost()
        let pool = pool(Self.org, memory: 32, registry: registry, host: host, fallback: FallbackVariable(),
                        heartbeat: HeartbeatVariable())
        let task = Task { await pool.run() }
        #expect(await eventually { await host.machines.count == 1 })
        let busy = await host.machines[0]
        busy.listen(); busy.runJob()
        #expect(await eventually { await host.machines.count == 2 })
        let idle = await host.machines[1]
        idle.listen()
        #expect(await eventually { await registry.variables == ["ubuntu-24.04", "homerun"] })

        await pool.setPaused("On battery.")
        #expect(await eventually { idle.stops >= 1 })
        #expect(busy.stops == 0)
        #expect(await registry.variables == ["ubuntu-24.04", "homerun", "ubuntu-24.04"])
        #expect(Heartbeat.parse(await registry.values(of: "HOMERUN_HEARTBEAT").last)?.os == [])
        #expect(await pool.status.paused == "On battery.")
        // No new runner while paused, also when the busy one finishes.
        busy.finish()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await host.running.isEmpty)
        let beats = await registry.values(of: "HOMERUN_HEARTBEAT").count

        await pool.setPaused(nil)
        #expect(await eventually { await host.running.count == 1 })
        #expect(await registry.values(of: "HOMERUN_HEARTBEAT").count == beats)   // not until one listens
        await host.running[0].listen()
        #expect(await eventually { await registry.variables.last == "homerun" })
        #expect(await eventually { Heartbeat.parse(await registry.values(of: "HOMERUN_HEARTBEAT").last)?.os == ["linux"] })
        task.cancel(); await task.value
    }

    @Test func pickedRepositoriesAnnounceServingOnceAPollWorksAndQueueNothingWhilePaused() async {
        let registry = FakeRegistry(), host = FakeHost()
        let repo = RunnerTarget.repository(owner: "vdk", name: "app")
        let pool = pool(.repositories(["vdk/app"]), registry: registry, host: host, fallback: FallbackVariable(),
                        heartbeat: HeartbeatVariable())
        await pool.setPaused("The Mac is too hot.")
        let task = Task { await pool.run() }
        #expect(await eventually { await pool.status.serving })
        await registry.setQueued([QueuedJob(id: 1, runID: 1, labels: ["self-hosted", "homerun"], target: repo)], at: repo)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await host.machines.isEmpty)
        #expect(await registry.variables == ["ubuntu-24.04"])
        await pool.setPaused(nil)
        #expect(await eventually { await registry.variables == ["ubuntu-24.04", "homerun"] })
        #expect(await eventually { await host.machines.count == 1 })
        #expect(await eventually { Heartbeat.parse(await registry.values(of: "HOMERUN_HEARTBEAT").last)?.os == ["linux"] })
        task.cancel(); await task.value
    }

    // MARK: On demand (repositories)

    @Test func startsRunnersOnlyForQueuedJobsWhoseLabelsMatch() async {
        let registry = FakeRegistry(), host = FakeHost()
        let repo = RunnerTarget.repository(owner: "vdk", name: "app")
        await registry.setQueued([
            QueuedJob(id: 1, runID: 1, labels: ["ubuntu-latest"], target: repo),
            QueuedJob(id: 2, runID: 1, labels: ["self-hosted", "macOS"], target: repo),
            QueuedJob(id: 3, runID: 1, labels: ["self-hosted", "homerun"], target: repo),
        ], at: repo)
        let task = Task { await pool(.repositories(["vdk/app"]), registry: registry, host: host).run() }
        #expect(await eventually { await host.machines.count == 1 })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await host.machines.count == 1)   // the same job is not dispatched twice
        #expect(await registry.registered.first?.target == repo)
        task.cancel(); await task.value
    }

    @Test func twoQueuedJobsOnA16GBMacRunOneAfterTheOther() async {
        let registry = FakeRegistry(), host = FakeHost()
        let repo = RunnerTarget.repository(owner: "vdk", name: "app")
        let jobs = [QueuedJob(id: 1, runID: 1, labels: ["self-hosted", "homerun"], target: repo),
                    QueuedJob(id: 2, runID: 1, labels: ["self-hosted", "homerun"], target: repo)]
        await registry.setQueued(jobs, at: repo)
        let task = Task { await pool(.repositories(["vdk/app"]), registry: registry, host: host).run() }
        #expect(await eventually { await host.machines.count == 1 })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await host.machines.count == 1)
        // The first runner took job 1 and finished; job 2 is still queued.
        await registry.setQueued([jobs[1]], at: repo)
        await host.machines[0].finish()
        #expect(await eventually { await host.machines.count == 2 })
        task.cancel(); await task.value
    }

    @Test func aPushedQueuedJobStartsARunnerWithoutWaitingForAPoll() async {
        let registry = FakeRegistry(), host = FakeHost()
        let repo = RunnerTarget.repository(owner: "vdk", name: "app")
        // Polls once at start (nothing queued yet), then not for 30 s.
        let pool = RunnerPool(configuration: PoolConfiguration(scope: .repositories(["vdk/app"]), environments: [environment()]),
                              registry: registry, host: host, budget: MemoryBudget(installedBytes: 16 * gib), machineID: "mac1",
                              sleep: { _ in try await Task.sleep(for: .seconds(30)) })
        let task = Task { await pool.run() }
        #expect(await eventually { await pool.status.serving })
        try? await Task.sleep(for: .milliseconds(50))
        // Routed by `vars.HOMERUN_RUNNER`: just `homerun`.
        let job = QueuedJob(id: 7, runID: 70, labels: ["homerun"], target: repo)
        await pool.jobEvent(job, action: "completed")
        await pool.jobEvent(QueuedJob(id: 8, runID: 80, labels: ["homerun"], target: .repository(owner: "vdk", name: "other")),
                            action: "queued")
        #expect(await host.machines.isEmpty)
        await pool.jobEvent(job, action: "queued")
        await pool.jobEvent(job, action: "queued")
        #expect(await host.machines.count == 1)
        #expect(await registry.registered.first?.target == repo)
        task.cancel(); await task.value
    }

    @Test func anOrganisationIgnoresPushedJobsItsWarmRunnerTakes() async {
        let registry = FakeRegistry(), host = FakeHost()
        let pool = pool(Self.org, registry: registry, host: host)
        let task = Task { await pool.run() }
        #expect(await eventually { await host.machines.count == 1 })
        await pool.jobEvent(QueuedJob(id: 9, runID: 90, labels: ["homerun"], target: .repository(owner: "NVMNovem", name: "app")),
                            action: "queued")
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await host.machines.count == 1)
        task.cancel(); await task.value
    }

    @Test func theVariableIsTakenBackWhereTheWatchdogSwitchedIt() async {
        let registry = FakeRegistry(), host = FakeHost()
        let pool = pool(Self.org, registry: registry, host: host, fallback: FallbackVariable())
        let task = Task { await pool.run() }
        #expect(await eventually { await host.machines.count == 1 })
        // Not announced yet: the first listening runner sets it anyway.
        await pool.takeBackVariable(at: ["NVMNovem"])
        #expect(await registry.variables == ["ubuntu-24.04"])
        await host.machines[0].listen()
        #expect(await eventually { await registry.variables == ["ubuntu-24.04", "homerun"] })
        await pool.takeBackVariable(at: ["other-org"])
        await pool.takeBackVariable(at: ["nvmnovem"])
        #expect(await registry.variables == ["ubuntu-24.04", "homerun", "homerun"])
        task.cancel(); await task.value
    }

    @Test func aPublicRepositoryIsRefusedUnlessOverridden() async {
        let registry = FakeRegistry(), host = FakeHost(), log = StatusLog()
        let repo = RunnerTarget.repository(owner: "vdk", name: "oss")
        await registry.setRepository(RepositoryFacts(fullName: "vdk/oss", visibility: .public))
        await registry.setQueued([QueuedJob(id: 1, runID: 1, labels: ["self-hosted"], target: repo)], at: repo)
        let task = Task { await pool(.repositories(["vdk/oss"]), registry: registry, host: host, collect: log).run() }
        #expect(await eventually { log.problems.contains { $0.contains("only serves private repositories") } })
        #expect(await registry.registered.isEmpty)
        task.cancel(); await task.value
    }

    @Test func statusShowsRunnersAndTheBudget() async {
        let registry = FakeRegistry(), host = FakeHost(), log = StatusLog()
        let p = pool(Self.org, registry: registry, host: host, collect: log)
        let task = Task { await p.run() }
        #expect(await eventually { await host.machines.count == 1 })
        await host.machines[0].runJob()
        #expect(await eventually { await p.status.runners.first?.state == .busy })
        let status = await p.status
        #expect(status.serving)
        #expect(status.budgetBytes == 10 * gib)
        #expect(status.usedBytes == 8 * gib)
        task.cancel(); await task.value
        #expect(log.last?.serving == false)
        #expect(log.last?.runners.isEmpty == true)
    }

    @Test func aJobShowsItsRepositoryAndIsRememberedWhenItFinishes() async {
        let registry = FakeRegistry(), host = FakeHost()
        let p = pool(Self.org, registry: registry, host: host)
        let task = Task { await p.run() }
        #expect(await eventually { await host.machines.count == 1 })
        let machine = await host.machines[0]
        let details = JobDetails(repository: "NVMNovem/app", workflow: "CI", branch: "main")
        machine.runJob()
        machine.send(.jobDetails(details))
        #expect(await eventually { await p.status.runners.first?.details == details })
        #expect(await p.status.runners.first?.jobStartedAt != nil)
        machine.send(.jobFinished("Failed"))
        #expect(await eventually { await p.status.recentJobs.count == 1 })
        let finished = await p.status.recentJobs[0]
        #expect(finished.job == "build" && finished.result == "Failed" && finished.details == details)
        #expect(!finished.succeeded && finished.startedAt != nil)
        task.cancel(); await task.value
    }
}

extension RunnerPoolTests {
    @Test func aDrainBeforeThePoolServesEndsIt() async {
        let registry = FakeRegistry(), host = FakeHost(), done = Flag()
        let p = pool(Self.org, registry: registry, host: host)
        await p.drain()   // as a restart right after start does, while run() still reconciles
        let task = Task { await p.run(); done.set() }
        #expect(await eventually { done.isSet })   // returns instead of serving forever
        #expect(await registry.registered.isEmpty)
        task.cancel(); await task.value
    }

    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }

    @Test func drainStopsIdleRunnersLetsBusyOnesFinishThenReturns() async {
        let registry = FakeRegistry(), host = FakeHost()
        let envs = [environment("default"), environment("lean", memory: 2 * gib, isDefault: false)]
        let p = pool(Self.org, envs, registry: registry, host: host)
        let task = Task { await p.run() }
        #expect(await eventually { await host.machines.count == 2 })
        let machines = await host.machines
        let busy = machines.first { $0.environment == "default" }!, idle = machines.first { $0.environment == "lean" }!
        busy.runJob()
        #expect(await eventually { await p.status.runners.contains { $0.state == .busy } })
        await p.drain()
        #expect(await eventually { idle.stops >= 1 })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(busy.stops == 0)
        #expect(await host.machines.count == 2)   // nothing new starts
        busy.finish()
        await task.value                           // returns by itself
        #expect(await registry.removed.count == 2)
    }
}

/// Image switch-over and build reservations.
@Suite struct RunnerPoolImageTests {
    func pool(_ envs: [RunnerEnvironment], memory: UInt64 = 16, registry: FakeRegistry, host: FakeHost) -> RunnerPool {
        RunnerPool(configuration: PoolConfiguration(scope: RunnerPoolTests.org, environments: envs),
                   registry: registry, host: host, budget: MemoryBudget(installedBytes: memory * gib),
                   machineID: "mac1", sleep: { _ in try await Task.sleep(for: .milliseconds(5)) })
    }

    @Test func anEnvironmentWaitsForItsFirstImage() async {
        let registry = FakeRegistry(), host = FakeHost()
        var unbuilt = environment()
        unbuilt.rootfs = ""
        let p = pool([unbuilt], registry: registry, host: host)
        let task = Task { await p.run() }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await host.machines.isEmpty)
        unbuilt.rootfs = "/images/default-1.ext4"
        await p.update(environments: [unbuilt])
        #expect(await eventually { await host.machines.count == 1 })
        #expect(await host.startedEnvironments.first?.rootfs == "/images/default-1.ext4")
        task.cancel(); await task.value
    }

    @Test func aNewImageReplacesIdleRunnersButNeverABusyOne() async {
        // 32 GB: room for a busy runner and an idle one.
        let registry = FakeRegistry(), host = FakeHost()
        var env = environment()
        let p = pool([env], memory: 32, registry: registry, host: host)
        let task = Task { await p.run() }
        #expect(await eventually { await host.machines.count == 1 })
        let busy = await host.machines[0]
        busy.listen(); busy.runJob()
        #expect(await eventually { await host.machines.count == 2 })
        let idle = await host.machines[1]
        idle.listen()

        env.rootfs = "/images/default-2.ext4"
        await p.update(environments: [env])
        #expect(await eventually { idle.stops >= 1 })
        #expect(busy.stops == 0)
        #expect(await eventually { await host.machines.count == 3 })
        #expect(await host.startedEnvironments.last?.rootfs == "/images/default-2.ext4")
        task.cancel(); await task.value
    }

    @Test func anAddedEnvironmentGetsAWarmRunnerWithoutARestart() async {
        let registry = FakeRegistry(), host = FakeHost()
        let p = pool([environment()], memory: 32, registry: registry, host: host)
        let task = Task { await p.run() }
        #expect(await eventually { await host.machines.count == 1 })
        await p.update(environments: [environment(), environment("lean", isDefault: false)])
        #expect(await eventually { await host.startedEnvironments.map(\.name) == ["default", "lean"] })
        task.cancel(); await task.value
    }

    @Test func aBuildReservationStopsIdleRunnersThatNoLongerFitAndHoldsNewOnes() async {
        // 16 GB: budget 10 GB. A 4 GB build fits only next to idle runners, which then do not fit.
        let registry = FakeRegistry(), host = FakeHost()
        let p = pool([environment()], registry: registry, host: host)
        let task = Task { await p.run() }
        #expect(await eventually { await host.machines.count == 1 })
        let idle = await host.machines[0]
        idle.listen()
        #expect(await p.reserve(4 * gib))
        #expect(await eventually { idle.stops >= 1 })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await host.running.isEmpty)
        await p.releaseReservation()
        #expect(await eventually { await host.running.count == 1 })
        task.cancel(); await task.value
    }

    @Test func aBuildDoesNotFitNextToABusyJobOnSixteenGigabytes() async {
        let registry = FakeRegistry(), host = FakeHost()
        let p = pool([environment()], registry: registry, host: host)
        let task = Task { await p.run() }
        #expect(await eventually { await host.machines.count == 1 })
        await host.machines[0].runJob()
        #expect(await eventually { await p.status.busyCount == 1 })
        #expect(await p.reserve(4 * gib) == false)
        task.cancel(); await task.value
    }
}
