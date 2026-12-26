import Foundation
import Testing
@testable import HomerunCore

/// The agent with an image builder: the first run builds by itself, a finished build switches new
/// jobs over without a restart, and old images are removed.
@Suite struct HomerunAgentImageTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-agent-img-\(UUID())")
    let registry = FakeRegistry(), host = FakeHost()
    let backend = ImageBuilderTests.Backend()

    func agent(caches: CacheStore? = nil) -> HomerunAgent {
        let registry = registry
        let paths = ImageBuilder.Paths(
            images: dir.appendingPathComponent("images"), downloads: dir.appendingPathComponent("downloads"),
            builds: dir.appendingPathComponent("builds"), logs: dir.appendingPathComponent("logs"),
            kernel: dir.appendingPathComponent("vmlinux"), initfs: dir.appendingPathComponent("initfs.ext4"),
            store: dir.appendingPathComponent("store"),
            xcode: dir.appendingPathComponent("xcode"), guestAgent: dir.appendingPathComponent("homerun-guest"))
        return HomerunAgent(.init(
            configurationFile: ConfigurationFile(url: dir.appendingPathComponent("config.json")),
            credentials: MemoryCredentials(token: "github_pat_x"), host: host,
            budget: MemoryBudget(installedBytes: 32 * gib), machineID: "m",
            makeRegistry: { _, _, _ in registry }, facts: { SystemFacts() }, readLog: { _, _ in "" },
            sleep: { _ in try await Task.sleep(for: .milliseconds(5)) },
            imageBuild: .init(paths: paths, backend: backend), caches: caches))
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
        // The pool gets the image inside the builder's finish hook, before the build is marked succeeded.
        #expect(await eventually { (try? await a.status().builds.first?.phase) == .succeeded })
        try await a.stop(drain: false)
    }

    @Test func aNewerRunnerRebuildsEnvironmentsThatFollowTheLatest() async throws {
        let a = agent()
        let pinned = EnvironmentRecipe(swiftVersions: ["6.2.4"], runnerVersion: "2.330.0")
        var configuration = configuration()
        configuration.environments.append(RunnerEnvironment(name: "pinned", rootfs: "", isDefault: false, recipe: pinned))
        try await a.setConfiguration(configuration)
        #expect(await eventually { (try? await a.configuration()?.environments.allSatisfy(\.hasImage)) == true })
        #expect(await a.checkRunnerUpdates().isEmpty)
        backend.setLatestRunner("2.341.0")
        #expect(await a.checkRunnerUpdates() == ["default"])
        #expect(await eventually { (try? await a.configuration()?.environments[0].built?.runnerVersion) == "2.341.0" })
        #expect(try await a.configuration()?.environments[1].built?.runnerVersion == "2.330.0")
    }

    @Test func leftoversOfAnInterruptedBuildAndOfMacOSAreRemoved() async throws {
        let fm = FileManager.default
        let build = dir.appendingPathComponent("builds/macos/big"), base = dir.appendingPathComponent("images/macos-27.0-26A1.macbase")
        let download = dir.appendingPathComponent("downloads/macos-27.0-26A1.ipsw.partial")
        for folder in [build, base, download] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let a = agent()
        var configuration = PoolConfiguration(scope: .organization(name: "o", runnerGroupID: 3), environments: [])
        let mac = RunnerEnvironment(name: "macos", os: .macOS, rootfs: "/elsewhere.macvm", isDefault: false)
        configuration.environments = [RunnerEnvironment(name: "default", rootfs: "/elsewhere.ext4"), mac]
        try await a.setConfiguration(configuration)
        try await a.start()
        #expect(!fm.fileExists(atPath: build.path))
        #expect(fm.fileExists(atPath: base.path) && fm.fileExists(atPath: download.path))
        // Without a macOS environment, macOS itself goes too.
        configuration.environments.removeLast()
        try await a.setConfiguration(configuration)
        #expect(!fm.fileExists(atPath: base.path) && !fm.fileExists(atPath: download.path))
        try await a.stop(drain: false)
    }

    @Test func aNewImageStartsWithAnEmptyCache() async throws {
        let store = CacheStore(defaultDirectory: dir.appendingPathComponent("caches"))
        let a = agent(caches: store)
        try await a.setConfiguration(configuration())
        #expect(await eventually { (try? await a.configuration()?.environments[0].hasImage) == true })
        let disk = store.disk("default", configured: nil)
        try FileManager.default.createDirectory(at: disk.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("built".utf8).write(to: disk)
        let first = try #require(try await a.configuration()?.environments[0].rootfs)
        try await Task.sleep(for: .milliseconds(1100))   // image names carry the second
        try await a.buildImage(environment: "default")
        #expect(await eventually { (try? await a.configuration()?.environments[0].rootfs) != first })
        #expect(!FileManager.default.fileExists(atPath: disk.path))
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

/// The agent and the build caches: sizes in the status, clearing, and what removes a cache.
@Suite struct HomerunAgentCacheTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-agent-cache-\(UUID())")
    var store: CacheStore { CacheStore(defaultDirectory: dir.appendingPathComponent("caches")) }

    func agent() -> HomerunAgent {
        let registry = FakeRegistry()
        return HomerunAgent(.init(
            configurationFile: ConfigurationFile(url: dir.appendingPathComponent("config.json")),
            credentials: MemoryCredentials(token: "github_pat_x"), host: FakeHost(),
            budget: MemoryBudget(installedBytes: 32 * gib), machineID: "m",
            makeRegistry: { _, _, _ in registry }, facts: { SystemFacts() }, readLog: { _, _ in "" },
            sleep: { _ in try await Task.sleep(for: .milliseconds(5)) }, caches: store))
    }

    func configuration(_ environments: [RunnerEnvironment] = [environment(), environment("extra", isDefault: false)],
                       folder: String? = nil) -> PoolConfiguration {
        PoolConfiguration(scope: .organization(name: "o", runnerGroupID: 3), environments: environments, cacheDirectory: folder)
    }

    func makeCache(_ name: String, folder: String? = nil) throws {
        let disk = store.disk(name, configured: folder)
        try FileManager.default.createDirectory(at: disk.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: 8192).write(to: disk)
    }

    func exists(_ name: String, folder: String? = nil) -> Bool {
        FileManager.default.fileExists(atPath: store.disk(name, configured: folder).path)
    }

    @Test func statusHasSizesAndClearingEmptiesOne() async throws {
        let a = agent()
        try await a.setConfiguration(configuration())
        try makeCache("default")
        #expect((try await a.status().caches["default"] ?? 0) >= 8192)
        #expect(try await a.status().caches["extra"] == nil)
        try await a.clearCache(environment: "default")
        #expect(try await a.status().caches.isEmpty)
        await #expect(throws: HomerunError.self) { try await a.clearCache(environment: "nope") }
    }

    @Test func removingAnEnvironmentOrTurningItsCacheOffRemovesTheCache() async throws {
        let a = agent()
        try await a.setConfiguration(configuration())
        try makeCache("default")
        try makeCache("extra")
        var off = environment()
        off.cache = CacheSettings(enabled: false)
        try await a.setConfiguration(configuration([off]))
        #expect(!exists("default"))
        #expect(!exists("extra"))
    }

    @Test func otherCacheSettingsKeepTheCache() async throws {
        let a = agent()
        try await a.setConfiguration(configuration())
        try makeCache("default")
        var changed = environment()
        changed.cache = CacheSettings(updates: .defaultBranchPushes)
        try await a.setConfiguration(configuration([changed, environment("extra", isDefault: false)]))
        #expect(exists("default"))
    }

    @Test func choosingAnotherFolderRemovesTheOldCaches() async throws {
        let a = agent()
        try await a.setConfiguration(configuration())
        try makeCache("default")
        let volume = dir.appendingPathComponent("volume").path
        // A folder that is not there (an unmounted volume) is refused.
        await #expect(throws: HomerunError.self) { try await a.setConfiguration(configuration(folder: volume)) }
        #expect(exists("default"))
        try FileManager.default.createDirectory(atPath: volume, withIntermediateDirectories: true)
        try await a.setConfiguration(configuration(folder: volume))
        #expect(!exists("default"))
        #expect(try await a.configuration()?.cacheDirectory == volume)
        try makeCache("default", folder: volume)
        #expect((try await a.status().caches["default"] ?? 0) >= 8192)
    }
}
