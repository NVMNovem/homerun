import Foundation
import Testing
@testable import HomerunCore

@Suite struct CacheStoreTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-caches-\(UUID())")
    var store: CacheStore { CacheStore(defaultDirectory: dir.appendingPathComponent("caches")) }

    @Test func requestsGoToTheChosenFolderOrApplicationSupport() throws {
        let env = environment()
        let here = try #require(store.request(for: env, vm: "vm-1", configured: nil))
        #expect(here.disk == dir.appendingPathComponent("caches/default.ext4").path)
        #expect(here.clone == dir.appendingPathComponent("caches/clones/vm-1.ext4").path)
        #expect(here.createDirectory)
        #expect(here.limitBytes == 40 * .gibibyte)
        #expect(here.updates == .allJobs)

        let external = try #require(store.request(for: env, vm: "vm-1", configured: "/Volumes/Spare"))
        #expect(external.disk == "/Volumes/Spare/Homerun Cache/default.ext4")
        #expect(external.clone == "/Volumes/Spare/Homerun Cache/clones/vm-1.ext4")
        // A volume that is not connected is never created under /Volumes.
        #expect(!external.createDirectory)
    }

    @Test func noCacheWhenOffOrForMacOS() {
        var off = environment()
        off.cache = CacheSettings(enabled: false)
        #expect(store.request(for: off, vm: "v", configured: nil) == nil)
        let mac = RunnerEnvironment(name: "mac", os: .macOS, rootfs: "/x")
        #expect(store.request(for: mac, vm: "v", configured: nil) == nil)
    }

    @Test func sizesAndClearing() throws {
        let caches = dir.appendingPathComponent("caches")
        try FileManager.default.createDirectory(at: caches.appendingPathComponent("clones"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 64 * 1024).write(to: caches.appendingPathComponent("default.ext4"))
        try Data("{}".utf8).write(to: caches.appendingPathComponent("default.json"))
        let sizes = store.allocatedBytes(["default", "other"], configured: nil)
        #expect((sizes["default"] ?? 0) >= 64 * 1024)
        #expect(sizes["other"] == nil)

        try store.clear("default", configured: nil)
        #expect(store.allocatedBytes(["default"], configured: nil).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: caches.appendingPathComponent("default.json").path))
        // Clearing what is not there is fine.
        try store.clear("other", configured: "/nowhere")
    }

    @Test func clearAllTouchesOnlyHomerunsFiles() throws {
        let chosen = dir.appendingPathComponent("volume")
        let folder = chosen.appendingPathComponent(CacheStore.folderName)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("clones"), withIntermediateDirectories: true)
        for name in ["default.ext4", "default.json", ".lock", "clones/vm.ext4"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        try Data("mine".utf8).write(to: chosen.appendingPathComponent("photos.jpg"))
        store.clearAll(configured: chosen.path)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(FileManager.default.fileExists(atPath: chosen.appendingPathComponent("photos.jpg").path))

        // Something of the person's in the folder stays, and so does the folder.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("default.ext4"))
        try Data().write(to: folder.appendingPathComponent("notes.txt"))
        store.clearAll(configured: chosen.path)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("notes.txt").path))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("default.ext4").path))
    }

    @Test func olderConfigurationsDecodeWithTheDefaults() throws {
        // What an agent before the cache wrote: no cache keys at all.
        let before = PoolConfiguration(scope: .repositories(["a/b"]), environments: [environment()])
        let old = try JSONEncoder().encode(before)
        #expect(!String(decoding: old, as: UTF8.self).contains("cache"))
        let configuration = try JSONDecoder().decode(PoolConfiguration.self, from: old)
        #expect(configuration.cacheDirectory == nil)
        #expect(configuration.environments[0].cacheSettings == CacheSettings())
        #expect(configuration.environments[0].usesCache)
    }

    @Test func aTinyLimitOrARelativeFolderIsRefused() {
        var env = environment()
        env.cache = CacheSettings(limitBytes: 1024)
        #expect(ConfigurationFile.problem(in: PoolConfiguration(scope: .repositories(["a/b"]), environments: [env])) != nil)
        #expect(ConfigurationFile.problem(in: PoolConfiguration(scope: .repositories(["a/b"]), environments: [environment()],
                                                                cacheDirectory: "Volumes/x")) != nil)
    }
}
