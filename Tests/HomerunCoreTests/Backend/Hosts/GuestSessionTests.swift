import Foundation
import Testing
@testable import HomerunCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

extension ProcessTests {
/// Both ends of the guest protocol over a socket pair, with bash as the "runner user".
@Suite struct GuestSessionTests {
    final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func add(_ more: Data) { lock.withLock { data.append(more) } }
        var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
    }

    /// Runs `entrypoint` through the protocol and returns the exit code the host sees.
    func run(_ entrypoint: String, executable: String = "/bin/bash", output: Output, stopWhen: String? = nil) async throws -> Int32 {
        var sockets: [Int32] = [0, 0]
        #if canImport(Glibc)
        let type = Int32(SOCK_STREAM.rawValue)
        #else
        let type = SOCK_STREAM
        #endif
        #expect(socketpair(AF_UNIX, type, 0, &sockets) == 0)
        let (host, guest) = (sockets[0], sockets[1])
        Thread.detachNewThread {
            GuestSession.run(descriptor: guest) { .init(executable: executable, arguments: ["-c", $0]) }
            close(guest)
        }
        let link = GuestLink(descriptor: host)
        if let stopWhen {
            Task {
                #expect(await eventually { output.text.contains(stopWhen) })
                link.requestStop()
            }
        }
        defer { close(host) }
        return try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(with: Result { try link.run(jitConfig: Redacted("SECRET-JIT"), entrypoint: entrypoint, output: output.add) })
            }
        }
    }

    @Test func runsTheEntrypointWithTheJITInItsEnvironmentOnly() async throws {
        let output = Output()
        let code = try await run(#"""
            [ "$JITCONFIG" = SECRET-JIT ] && echo "has it"
            echo problem >&2
            exit 7
            """#, output: output)
        #expect(code == 7)
        #expect(output.text.contains("has it\n") && output.text.contains("problem\n"))
        #expect(!output.text.contains("SECRET-JIT"))
    }

    @Test func largeOutputArrivesWhole() async throws {
        let output = Output()
        #expect(try await run("head -c 300000 /dev/zero | tr '\\0' x; echo; echo end", output: output) == 0)
        #expect(output.text.count == 300_005)
        #expect(output.text.hasSuffix("\nend\n"))
    }

    @Test func stopReachesTheRunner() async throws {
        let output = Output()
        let code = try await run("trap 'echo bye; exit 9' TERM; echo ready; while true; do sleep 0.05; done",
                                 output: output, stopWhen: "ready")
        #expect(code == 9)
        #expect(output.text.contains("bye"))
    }

    @Test func aProcessTheJobLeavesBehindDoesNotHoldUpTheEnd() async throws {
        let started = Date()
        #expect(try await run("sleep 20 & echo done", output: Output()) == 0)
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func aRunnerThatCannotStartIsReported() async throws {
        await #expect(throws: HomerunError.self) { _ = try await run("true", executable: "/nowhere", output: Output()) }
    }
}
}
