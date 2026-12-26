import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// One child process with its output on a pipe, for the guest agent. Unlike Foundation's `Process`:
///
/// - its end is the end of that one process (`waitpid`), also when something it started lives on;
/// - it leads its own process group with default signals, so `sudo` passes our SIGTERM on to the
///   command it runs;
/// - on macOS it inherits no other descriptor, so a job never holds the connection to the host.
final class ChildProcess: Sendable {
    let pid: pid_t
    /// The child's stdout and stderr, in order. The caller reads it to the end.
    let output: FileHandle

    init(executable: String, arguments: [String], environment: [String: String]) throws {
        var pipes: [Int32] = [0, 0]
        guard pipe(&pipes) == 0 else { throw Self.failure("pipe", errno) }
        let (readEnd, writeEnd) = (pipes[0], pipes[1])
        _ = fcntl(readEnd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(writeEnd, F_SETFD, FD_CLOEXEC)
        defer { close(writeEnd) }

        #if canImport(Glibc)
        var actions = posix_spawn_file_actions_t(), attributes = posix_spawnattr_t()
        #else
        var actions: posix_spawn_file_actions_t?, attributes: posix_spawnattr_t?
        #endif
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, writeEnd, 1)
        posix_spawn_file_actions_adddup2(&actions, writeEnd, 2)

        var none = sigset_t(), every = sigset_t()
        sigemptyset(&none)
        sigfillset(&every)
        // Always ignored or uncatchable; asking for their default is an error on some systems.
        sigdelset(&every, SIGKILL)
        sigdelset(&every, SIGSTOP)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &every)
        posix_spawnattr_setpgroup(&attributes, 0)
        var flags = Int32(POSIX_SPAWN_SETPGROUP) | Int32(POSIX_SPAWN_SETSIGMASK) | Int32(POSIX_SPAWN_SETSIGDEF)
        #if canImport(Darwin)
        flags |= Int32(POSIX_SPAWN_CLOEXEC_DEFAULT)
        #endif
        posix_spawnattr_setflags(&attributes, Int16(flags))

        var argv: [UnsafeMutablePointer<CChar>?] = ([executable] + arguments).map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var child = pid_t()
        let status = posix_spawn(&child, executable, &actions, &attributes, &argv, &envp)
        guard status == 0 else {
            close(readEnd)
            throw Self.failure(executable, status)
        }
        pid = child
        output = FileHandle(fileDescriptor: readEnd, closeOnDealloc: true)
    }

    private static func failure(_ what: String, _ code: Int32) -> HomerunError {
        .host("\(what): \(String(cString: strerror(code)))")
    }

    func terminate() { kill(pid, SIGTERM) }

    /// Waits for the process and returns its exit code (128 + the signal that ended it, as shells
    /// do). Call once.
    func wait() -> Int32 {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            guard errno == EINTR else { return -1 }
        }
        let signal = status & 0x7F
        return signal == 0 ? (status >> 8) & 0xFF : 128 + signal
    }
}
