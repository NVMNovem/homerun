import Foundation
import Testing
@testable import HomerunCore

/// The agent with an image builder: the first run builds by itself, a finished build switches new
/// jobs over without a restart, and old images are removed.
@Suite struct HomerunAgentImageTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-agent-img-\(UUID())")
    let registry = FakeRegistry(), host = FakeHost()
    let backend = ImageBuilderTests.Backend()

    func agent() -> HomerunAgent {
        let registry = registry
        let paths = ImageBuilder.Paths(
            images: dir.appendingPathComponent("images"), downloads: dir.appendingPathComponent("downloads"),
            builds: dir.appendingPathComponent("builds"), logs: dir.appendingPathComponent("logs"),
            kernel: dir.appendingPathComponent("vmlinux"), initfs: dir.appendingPathComponent("initfs.ext4"),
            store: dir.appendingPathComponent("store"))
        return HomerunAgent(.init(
            configurationFile: ConfigurationFile(url: dir.appendingPathComponent("config.json")),
            credentials: MemoryCredentials(token: "github_pat_x"), host: host,
            budget: MemoryBudget(installedBytes: 32 * gib), machineID: "m",
            makeRegistry: { _, _, _ in registry }, facts: { SystemFacts() }, readLog: { _, _ in "" },
            sleep: { _ in try await Task.sleep(for: .milliseconds(5)) },
            imageBuild: .init(paths: paths, backend: backend)))
    }

    let recipe = EnvironmentRecipe(swiftVersions: ["6.2.4"])

    func configuration(_ rootfs: String = "", recipe: EnvironmentRecipe? = nil) -> PoolConfiguration {
        PoolConfiguration(scope: .organization(name: "o", runnerGroupID: 3),
                          environments: [RunnerEnvironment(name: "default", rootfs: rootfs, recipe: recipe ?? self.recipe)])
    }

    @Test func theFirstSetupBuildsTheImageThenServesIt() async throws {
        let a = agent()
        try await a.setConfiguration(configuration())
        try await a.start()
        #expect(await eventually { (try? await a.configuration()?.environments[0].hasImage) == true })
        let configured = try #require(try await a.configuration()?.environments[0])
        #expect(configured.built?.runnerVersion == "2.340.0")
        #expect(await eventually { await host.machines.count == 1 })
        #expect(await host.startedEnvironments[0].rootfs == configured.rootfs)
        #expect(try await a.status().builds.first?.phase == .succeeded)
        try await a.stop(drain: false)
    }

    @Test func aRebuildSwitchesNewJobsAndRemovesTheImageBeforeLast() async throws {
        let a = agent()
        try await a.setConfiguration(configuration())
        #expect(await eventually { (try? await a.configuration()?.environments[0].hasImage) == true })
        let first = try #require(try await a.configuration()?.environments[0].rootfs)
        try await Task.sleep(for: .milliseconds(1100))   // image names carry the second
        try await a.buildImage(environment: "default")
        #expect(await eventually { (try? await a.configuration()?.environments[0].rootfs) != first })
        let second = try #require(try await a.configuration()?.environments[0])
        #expect(second.previousRootfs == first)
        #expect(FileManager.default.fileExists(atPath: first))

        try await Task.sleep(for: .milliseconds(1100))
        try await a.buildImage(environment: "default")
        #expect(await eventually { (try? await a.configuration()?.environments[0].rootfs) != second.rootfs })
        #expect(await eventually { !FileManager.default.fileExists(atPath: first) })
        #expect(FileManager.default.fileExists(atPath: second.rootfs))
    }

    @Test func changingOnlyEnvironmentsDoesNotRestartThePool() async throws {
        let a = agent()
        let image = dir.appendingPathComponent("imported.ext4").path
        try await a.setConfiguration(configuration(image, recipe: nil).withoutRecipes)
        try await a.start()
        #expect(await eventually { await host.machines.count == 1 })
        let busy = await host.machines[0]
        busy.listen(); busy.runJob()
        var changed = configuration(image, recipe: nil).withoutRecipes
        changed.environments.append(RunnerEnvironment(name: "lean", rootfs: image, memoryBytes: 4 * gib, isDefault: false))
        try await a.setConfiguration(changed)   // would wait for the busy job if it restarted
        #expect(busy.stops == 0)
        #expect(await eventually { await host.startedEnvironments.map(\.name).contains("lean") })
        try await a.stop(drain: false)
    }

    @Test func anImportedImageCannotBeRebuilt() async throws {
        let a = agent()
        try await a.setConfiguration(configuration("/a.ext4").withoutRecipes)
        await #expect(throws: HomerunError.self) { try await a.buildImage(environment: "default") }
    }
}

private extension PoolConfiguration {
    var withoutRecipes: PoolConfiguration {
        var c = self
        for i in c.environments.indices { c.environments[i].recipe = nil }
        return c
    }
}
