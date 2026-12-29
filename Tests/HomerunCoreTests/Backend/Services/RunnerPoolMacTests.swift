import Foundation
import Testing
@testable import HomerunCore

/// macOS and Linux environments next to each other: the two-VM cap and the shared memory budget.
@Suite struct RunnerPoolMacTests {
    static let org = RunnerScope.organization(name: "NVMNovem", runnerGroupID: 7)
    static let repo = RunnerTarget.repository(owner: "vdk", name: "app")

    func pool(_ scope: RunnerScope, _ envs: [RunnerEnvironment], memory: UInt64, registry: FakeRegistry, host: FakeHost,
              fallback: FallbackVariable? = nil, heartbeat: HeartbeatVariable? = nil) -> RunnerPool {
        RunnerPool(configuration: PoolConfiguration(scope: scope, environments: envs, pollSeconds: 1,
                                                    fallbackVariable: fallback, heartbeatVariable: heartbeat),
                   registry: registry, host: host, budget: MemoryBudget(installedBytes: memory * gib),
                   machineID: "mac1",
                   // Short waits pass at once; the idle timer (hours) never fires in these tests.
                   sleep: { try await Task.sleep(for: $0 >= .seconds(3600) ? .seconds(60) : .milliseconds(5)) })
    }

    func macJobs(_ ids: ClosedRange<Int>) -> [QueuedJob] {
        ids.map { QueuedJob(id: $0, runID: $0, labels: ["self-hosted", "homerun-macos"], target: Self.repo) }
    }

    @Test func neverMoreThanTwoMacVMsHoweverMuchMemoryThereIs() async {
        let registry = FakeRegistry(), host = FakeHost()
        await registry.setQueued(macJobs(1...4), at: Self.repo)
        let task = Task { await pool(.repositories(["vdk/app"]), [environment(), macEnvironment()], memory: 128,
                                     registry: registry, host: host).run() }
        #expect(await eventually { await host.running.count == 2 })
        try? await Task.sleep(for: .milliseconds(150))
        #expect(await host.machines.count == 2)
        // A slot that comes free is used again.
        await host.machines[0].finish()
        #expect(await eventually { await host.machines.count == 3 })
        #expect(await host.running.count == 2)
        task.cancel(); await task.value
    }

    @Test func idleMacRunnersCountAndLinuxRunsNextToThem() async {
        // Two macOS environments keep one idle VM each; that is the cap. When one turns busy it gets
        // no successor, while Linux still does.
        let registry = FakeRegistry(), host = FakeHost()
        let task = Task { await pool(Self.org, [environment(), macEnvironment(), macEnvironment("xcode")], memory: 128,
                                     registry: registry, host: host).run() }
        #expect(await eventually { await host.machines.count == 3 })
        for machine in await host.machines { machine.listen(); machine.runJob() }
        #expect(await eventually { await host.machines.count == 4 })
        try? await Task.sleep(for: .milliseconds(150))
        #expect(await host.machines.count == 4)
        #expect(await host.machines[3].environment == "default")
        task.cancel(); await task.value
    }

    @Test func macAndLinuxShareOneMemoryBudget() async {
        // 16 GB: a budget of 10 GB holds one 8 GB job, whichever OS it is.
        let registry = FakeRegistry(), host = FakeHost()
        let task = Task { await pool(Self.org, [environment(), macEnvironment()], memory: 16, registry: registry, host: host).run() }
        #expect(await eventually { await host.machines.count == 2 })
        let machines = await host.machines
        let mac = machines.first { $0.environment == "macos" }!, linux = machines.first { $0.environment == "default" }!
        mac.listen(); linux.listen()
        linux.runJob()
        #expect(await eventually { mac.stops >= 1 })
        #expect(linux.stops == 0)
        task.cancel(); await task.value
    }

    @Test func aMacBuildTakesTheSlotOfAnIdleRunnerNeverOfABusyOne() async {
        let registry = FakeRegistry(), host = FakeHost()
        let pool = pool(Self.org, [macEnvironment(), macEnvironment("xcode")], memory: 128, registry: registry, host: host)
        let task = Task { await pool.run() }
        #expect(await eventually { await host.machines.count == 2 })
        let machines = await host.machines
        machines[0].listen(); machines[1].listen()
        machines[0].runJob()
        #expect(await eventually { await pool.status.busyCount == 1 })
        #expect(await pool.reserve(8 * gib, os: .macOS) == false)
        #expect(await eventually { machines[1].stops >= 1 })
        #expect(await eventually { await pool.reserve(8 * gib, os: .macOS) })
        #expect(machines[0].stops == 0)
        // Nothing takes the build's slot until it is released.
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await host.machines.count == 2)
        await pool.releaseReservation()
        #expect(await eventually { await host.machines.count == 3 })
        task.cancel(); await task.value
    }

    @Test func onlyALinuxRunnerSetsTheRoutingVariable() async {
        let registry = FakeRegistry(), host = FakeHost()
        let pool = pool(Self.org, [environment(), macEnvironment()], memory: 128, registry: registry, host: host,
                        fallback: FallbackVariable(), heartbeat: HeartbeatVariable())
        let task = Task { await pool.run() }
        #expect(await eventually { await host.machines.count == 2 })
        let machines = await host.machines
        machines.first { $0.environment == "macos" }!.listen()
        #expect(await eventually { Heartbeat.parse(await registry.values(of: "HOMERUN_HEARTBEAT").last)?.os == ["linux", "macos"] })
        #expect(await registry.variables == ["ubuntu-24.04"])      // reconcile's reset only
        machines.first { $0.environment == "default" }!.listen()
        #expect(await eventually { await registry.variables == ["ubuntu-24.04", "homerun"] })
        task.cancel(); await task.value
    }

    /// Jobs routed by the variable or the heartbeat ask for `homerun`, which X64 runners lack.
    @Test func anX64RunnerAnnouncesNoPlainLinux() async {
        let registry = FakeRegistry(), host = FakeHost()
        let x64 = RunnerEnvironment(name: "x64", arch: .x64, rootfs: "/x.ext4", isDefault: false)
        let pool = pool(Self.org, [x64, macEnvironment()], memory: 128, registry: registry, host: host,
                        fallback: FallbackVariable(), heartbeat: HeartbeatVariable())
        let task = Task { await pool.run() }
        #expect(await eventually { await host.machines.count == 2 })
        for machine in await host.machines { machine.listen() }
        #expect(await eventually { Heartbeat.parse(await registry.values(of: "HOMERUN_HEARTBEAT").last)?.os == ["macos"] })
        #expect(await registry.variables == ["ubuntu-24.04"])      // reconcile's reset only
        task.cancel(); await task.value
    }

    @Test func aRunnerThatNeverListensIsAProblemNotATightLoop() async {
        let registry = FakeRegistry(), host = FakeHost()
        let pool = pool(Self.org, [macEnvironment()], memory: 32, registry: registry, host: host)
        let task = Task { await pool.run() }
        #expect(await eventually { await host.machines.count == 1 })
        await host.machines[0].finish()
        #expect(await eventually { await pool.status.problem?.contains("stopped before its runner was ready") == true })
        #expect(await eventually { await host.machines.count == 2 })
        await host.machines[1].listen()
        #expect(await eventually { await pool.status.problem == nil })
        task.cancel(); await task.value
    }
}
