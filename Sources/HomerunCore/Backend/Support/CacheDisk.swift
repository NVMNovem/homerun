import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// One job's use of an environment's cache disk, in `homerun-vm`: make the disk if there is none,
/// clone it for the VM, and afterwards either promote the clone to be the new disk (one atomic
/// `rename(2)`) or throw it away.
///
/// Next to the disk, `<environment>.json` holds its generation: a fresh id each time the disk is
/// made. Clearing the cache deletes both, so a job that cloned the old disk cannot bring it back.
/// Two jobs of one generation may both promote; the last one to finish wins, and the other's
/// update is lost (a slower next build, never a wrong one). Formatting and cloning are passed in,
/// so this is tested on Linux.
public struct CacheDisk: Sendable {
    public struct Generation: Sendable, Equatable, Codable {
        public var id: String
        public var limitBytes: UInt64
    }

    public let request: CacheRequest
    private let format: @Sendable (_ path: String, _ bytes: UInt64) throws -> Void
    private let clone: @Sendable (_ source: String, _ destination: String) throws -> Void

    public init(request: CacheRequest,
                format: @escaping @Sendable (_ path: String, _ bytes: UInt64) throws -> Void,
                clone: @escaping @Sendable (_ source: String, _ destination: String) throws -> Void) {
        self.request = request
        self.format = format
        self.clone = clone
    }

    var directory: String { (request.disk as NSString).deletingLastPathComponent }
    var generationPath: String { Self.generationPath(disk: request.disk) }

    static func generationPath(disk: String) -> String { (disk as NSString).deletingPathExtension + ".json" }

    /// Makes the disk if it is missing or has another size, then clones it to `request.clone`.
    /// Returns the generation the clone belongs to. Throws when the cache folder is missing (an
    /// external volume that is not mounted) or the volume cannot clone (not APFS); the job then
    /// runs without the cache.
    public func checkOut() throws -> Generation {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        if !fm.fileExists(atPath: directory, isDirectory: &isDirectory) || !isDirectory.boolValue {
            guard request.createDirectory else { throw HomerunError.host("the cache folder \(directory) is not there") }
            try fm.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        }
        try fm.createDirectory(atPath: (request.clone as NSString).deletingLastPathComponent,
                               withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return try Self.withLock(directory: directory) {
            var generation = readGeneration()
            if generation?.limitBytes != request.limitBytes || !fm.fileExists(atPath: request.disk) {
                // Gone first, so a failure below leaves no generation that names a stale disk.
                try? fm.removeItem(atPath: generationPath)
                try? fm.removeItem(atPath: request.disk)
                let temp = request.disk + ".new"
                try? fm.removeItem(atPath: temp)
                do {
                    try format(temp, request.limitBytes)
                    try Self.rename(temp, request.disk)
                } catch {
                    try? fm.removeItem(atPath: temp)
                    throw error
                }
                let made = Generation(id: UUID().uuidString, limitBytes: request.limitBytes)
                try JSONEncoder().encode(made).write(to: URL(fileURLWithPath: generationPath), options: .atomic)
                generation = made
            }
            try? fm.removeItem(atPath: request.clone)
            try clone(request.disk, request.clone)
            return generation!
        }
    }

    /// The job may update the cache: the clone becomes the disk, unless the cache was cleared or
    /// resized since ``checkOut()``. Returns whether it did. The clone is gone afterwards either way.
    @discardableResult
    public func promote(from generation: Generation) -> Bool {
        let promoted = (try? Self.withLock(directory: directory) { () -> Bool in
            guard readGeneration() == generation else { return false }
            try Self.rename(request.clone, request.disk)
            return true
        }) ?? false
        if !promoted { discard() }
        return promoted
    }

    /// Throws the clone away: the job crashed, timed out, was stopped, or may not update the cache.
    public func discard() {
        try? FileManager.default.removeItem(atPath: request.clone)
    }

    private func readGeneration() -> Generation? {
        guard let data = FileManager.default.contents(atPath: generationPath) else { return nil }
        return try? JSONDecoder().decode(Generation.self, from: data)
    }

    static func rename(_ from: String, _ to: String) throws {
        guard Foundation.rename(from, to) == 0 else {
            throw HomerunError.host("cannot move \(from) to \(to): \(String(cString: strerror(errno)))")
        }
    }

    /// Runs `body` holding an exclusive `flock` on the cache folder's `.lock`, shared by every
    /// `homerun-vm` and the agent, so making, promoting and clearing a disk never interleave.
    public static func withLock<T>(directory: String, _ body: () throws -> T) throws -> T {
        let path = (directory as NSString).appendingPathComponent(".lock")
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw HomerunError.host("cannot open \(path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            guard errno == EINTR else { throw HomerunError.host("cannot lock \(path): \(String(cString: strerror(errno)))") }
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
}

/// Watches a VM's console for the line the entrypoint prints when the job ended normally and may
/// update the cache: `homerun-cache <nonce> keep`. The nonce is new for every VM and only the
/// entrypoint gets it, so the job's own output cannot say "keep" by accident.
public struct CacheVerdictScanner: Sendable {
    private let expected: String
    private var partial = ""
    public private(set) var keep = false

    public init(nonce: String) { expected = "homerun-cache \(nonce) keep" }

    public mutating func feed(_ data: Data) {
        guard !keep else { return }
        partial += String(decoding: data, as: UTF8.self)
        var lines = partial.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        partial = String(lines.removeLast().suffix(4096))
        if lines.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines) == expected }) { keep = true }
    }
}
