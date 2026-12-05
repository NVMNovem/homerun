import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// An exclusive `flock` on a file, held for the agent's lifetime. A second agent (or a
/// `homerun serve --foreground` debug run) cannot take it, so two pools never run for one user.
/// The kernel drops the lock when the process dies, so a crash never leaves it stuck.
public final class AgentLock: @unchecked Sendable {
    private let fd: Int32
    public let path: String

    /// Throws ``HomerunError/host(_:)`` when another process holds the lock.
    public init(path: String) throws {
        let dir = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw HomerunError.host("cannot open \(path): \(String(cString: strerror(errno)))") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw HomerunError.host("another Homerun agent is already running for this user (\(path) is locked)")
        }
        // The pid, for `homerun doctor`.
        _ = ftruncate(fd, 0)
        let pid = "\(getpid())\n"
        _ = pid.withCString { write(fd, $0, strlen($0)) }
        self.fd = fd
        self.path = path
    }

    deinit {
        flock(fd, LOCK_UN)
        close(fd)
    }
}
