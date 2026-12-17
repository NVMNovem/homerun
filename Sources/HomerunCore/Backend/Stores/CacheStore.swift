import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Where the build caches live and what they take: `<folder>/<environment>.ext4` (the disk),
/// `<environment>.json` (its generation, ``CacheDisk``) and `clones/` (one per running VM). The
/// folder is Application Support's `caches`, or `Homerun Cache` in a folder the person chose.
public struct CacheStore: Sendable {
    public static let folderName = "Homerun Cache"
    /// Used when the person chose no folder.
    public let defaultDirectory: URL

    public init(defaultDirectory: URL) { self.defaultDirectory = defaultDirectory }

    /// The folder for `configured` (``PoolConfiguration/cacheDirectory``).
    public func directory(configured: String?) -> URL {
        guard let configured else { return defaultDirectory }
        return URL(fileURLWithPath: configured).appendingPathComponent(Self.folderName)
    }

    public func disk(_ environment: String, configured: String?) -> URL {
        directory(configured: configured).appendingPathComponent("\(environment).ext4")
    }

    public func clones(configured: String?) -> URL {
        directory(configured: configured).appendingPathComponent("clones")
    }

    /// What `homerun-vm` needs for one VM of `environment`; nil when it gets no cache.
    public func request(for environment: RunnerEnvironment, vm: String, configured: String?) -> CacheRequest? {
        guard environment.usesCache else { return nil }
        let settings = environment.cacheSettings
        return CacheRequest(disk: disk(environment.name, configured: configured).path,
                            clone: clones(configured: configured).appendingPathComponent("\(vm).ext4").path,
                            limitBytes: settings.limitBytes, updates: settings.updates,
                            createDirectory: configured == nil)
    }

    /// Bytes on disk of each environment's cache that exists (the disk is sparse).
    public func allocatedBytes(_ environments: [String], configured: String?) -> [String: UInt64] {
        var sizes: [String: UInt64] = [:]
        for name in environments {
            if let bytes = Self.allocatedBytes(of: disk(name, configured: configured).path) { sizes[name] = bytes }
        }
        return sizes
    }

    /// Deletes an environment's cache; the next job starts with an empty one. Running jobs keep
    /// their clone but cannot promote it any more.
    public func clear(_ environment: String, configured: String?) throws {
        let folder = directory(configured: configured).path
        guard FileManager.default.fileExists(atPath: folder) else { return }
        let disk = disk(environment, configured: configured).path
        try CacheDisk.withLock(directory: folder) {
            try? FileManager.default.removeItem(atPath: CacheDisk.generationPath(disk: disk))
            if FileManager.default.fileExists(atPath: disk) { try FileManager.default.removeItem(atPath: disk) }
        }
    }

    /// Deletes every cache in the folder for `configured` (the caches moved elsewhere). Only
    /// Homerun's own files: `*.ext4`, their generations, `clones/` and the lock.
    public func clearAll(configured: String?) {
        let fm = FileManager.default
        let folder = directory(configured: configured)
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasSuffix(".ext4") || name.hasSuffix(".ext4.new") || name.hasSuffix(".json") || name == "clones" || name == ".lock" {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        // Remove the folder itself if that left it empty (a chosen folder keeps no trace).
        if (try? fm.contentsOfDirectory(atPath: folder.path))?.isEmpty == true { try? fm.removeItem(at: folder) }
    }

    /// Clones left by VMs of a previous agent (it crashed). Returns how many were removed.
    public func removeClones(configured: String?) -> Int {
        let fm = FileManager.default
        let folder = clones(configured: configured)
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return 0 }
        return names.filter { (try? fm.removeItem(at: folder.appendingPathComponent($0))) != nil }.count
    }

    static func allocatedBytes(of path: String) -> UInt64? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return UInt64(info.st_blocks) * 512
    }
}
