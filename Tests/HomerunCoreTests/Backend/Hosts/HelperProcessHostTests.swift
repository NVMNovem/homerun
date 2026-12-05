import Foundation
import Testing
@testable import HomerunCore

/// Runs the host against a stand-in `homerun-vm`: a shell script that reads the request and the JIT
/// config from stdin like the real helper, prints runner-style output, and records what it got.
@Suite struct HelperProcessHostTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-helper-\(UUID())")

    func makeHost(script: String) throws -> HelperProcessHost {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let helper = dir.appendingPathComponent("homerun-vm")
        try ("#!/bin/sh\n" + script).write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        for f in ["vmlinux", "initfs.ext4", "default.ext4"] {
            _ = FileManager.default.createFile(atPath: dir.appendingPathComponent(f).path, contents: Data())
        }
        return HelperProcessHost(paths: .init(helper: helper, kernel: dir.appendingPathComponent("vmlinux"),
                                              initfs: dir.appendingPathComponent("initfs.ext4"),
                                              vms: dir.appendingPathComponent("vms"), logs: dir.appendingPathComponent("logs")),
                                 stopGrace: .seconds(2))
    }

    var env: RunnerEnvironment { RunnerEnvironment(name: "default", rootfs: dir.appendingPathComponent("default.ext4").path) }

    final class Events: @unchecked Sendable {
        let lock = NSLock(); var all: [MachineEvent] = []
        func add(_ e: MachineEvent) { lock.withLock { all.append(e) } }
        var list: [MachineEvent] { lock.withLock { all } }
    }

    @Test func passesTheJITOnStdinOnlyAndReportsRunnerOutput() async throws {
        let host = try makeHost(script: """
            read -r request; read -r jit
            echo "$request" > "\(dir.path)/request.json"
            echo "$jit" > "\(dir.path)/jit.txt"
            echo "$@" > "\(dir.path)/argv.txt"
            env > "\(dir.path)/env.txt"
            echo "2026-12-05 10:00:00Z: Listening for Jobs"
            echo "2026-12-05 10:00:02Z: Running job: build"
            echo "2026-12-05 10:00:09Z: Job build completed with result: Succeeded"
            exit 0
            """)
        try await host.prepare(env)
        let events = Events()
        let machine = try await host.start(name: "homerun-m-1", environment: env, jitConfig: Redacted("SECRET-JIT"),
                                           onEvent: events.add)
        #expect(await machine.waitUntilExit() == 0)
        #expect(await eventually { events.list == [.listening, .jobStarted("build"), .jobFinished("Succeeded")] })

        let read = { (f: String) in (try? String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)) ?? "" }
        #expect(read("jit.txt") == "SECRET-JIT\n")
        #expect(read("argv.txt") == "run\n")
        #expect(!read("env.txt").contains("SECRET-JIT"))
        let request = try JSONDecoder().decode(HelperRequest.self, from: Data(read("request.json").utf8))
        #expect(request.name == "homerun-m-1")
        #expect(request.memoryBytes == 8 * gib)
        #expect(!read("request.json").contains("SECRET-JIT"))
        // The runner's output is kept in a per-runner log, readable by the user only.
        let log = dir.appendingPathComponent("logs/homerun-m-1.log").path
        #expect(read("logs/homerun-m-1.log").contains("Running job: build"))
        let perms = try FileManager.default.attributesOfItem(atPath: log)[.posixPermissions] as? NSNumber
        #expect(perms?.intValue == 0o600)
    }

    @Test func stopSendsSIGTERMAndTheHelperExits() async throws {
        let host = try makeHost(script: """
            trap 'echo stopped > "\(dir.path)/stopped"; exit 143' TERM
            read -r request; read -r jit
            echo "Listening for Jobs"
            while true; do sleep 0.05; done
            """)
        let events = Events()
        let machine = try await host.start(name: "n", environment: env, jitConfig: Redacted("j"), onEvent: events.add)
        #expect(await eventually { events.list == [.listening] })
        await machine.stop()
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("stopped").path))
        await machine.stop()   // twice is fine
    }

    @Test func aHelperIgnoringSIGTERMIsKilledAfterTheGrace() async throws {
        let host = try makeHost(script: """
            trap '' TERM
            read -r request; read -r jit
            while true; do sleep 0.05; done
            """)
        let machine = try await host.start(name: "n", environment: env, jitConfig: Redacted("j"), onEvent: { _ in })
        try await Task.sleep(for: .milliseconds(200))
        let start = ContinuousClock.now
        await machine.stop()
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func prepareNamesWhatIsMissing() async throws {
        let host = try makeHost(script: "exit 0")
        try FileManager.default.removeItem(at: dir.appendingPathComponent("vmlinux"))
        await #expect(throws: HomerunError.self) { try await host.prepare(env) }
    }

    @Test func leftoverVMDirectoriesAreRemoved() async throws {
        let host = try makeHost(script: "exit 0")
        for n in ["a", "b"] {
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("vms/\(n)"), withIntermediateDirectories: true)
        }
        #expect(await host.removeLeftovers() == 2)
        #expect(await host.removeLeftovers() == 0)
    }
}
