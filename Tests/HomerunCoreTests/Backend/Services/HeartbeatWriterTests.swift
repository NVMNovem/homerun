import Foundation
import Testing
@testable import HomerunCore

@Suite struct HeartbeatWriterTests {
    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _writes: [Heartbeat] = []
        private var _sleeps: [Duration] = []
        var failuresLeft = 0
        var writes: [Heartbeat] { lock.withLock { _writes } }
        var sleeps: [Duration] { lock.withLock { _sleeps } }
        func write(_ h: Heartbeat) throws {
            try lock.withLock {
                if failuresLeft > 0 { failuresLeft -= 1; throw HomerunError.refused("offline") }
                _writes.append(h)
            }
        }
        func slept(_ d: Duration) { lock.withLock { _sleeps.append(d) } }
    }

    @Test func writesEveryIntervalWithTheServedSystems() async {
        let r = Recorder()
        let writer = HeartbeatWriter(variable: HeartbeatVariable(intervalSeconds: 60), serving: { [.linux] },
                                     write: { try r.write($0) },
                                     sleep: { d in r.slept(d); try await Task.sleep(for: .milliseconds(2)) })
        let task = Task { await writer.run() }
        #expect(await eventually { r.writes.count >= 3 })
        task.cancel(); await task.value
        #expect(r.writes.allSatisfy { $0.os == ["linux"] })
        #expect(r.sleeps.prefix(3).allSatisfy { $0 == .seconds(60) })
    }

    @Test func backsOffWhileGitHubIsUnreachableThenGoesBackToTheInterval() async {
        let r = Recorder()
        r.failuresLeft = 3
        let writer = HeartbeatWriter(variable: HeartbeatVariable(intervalSeconds: 60), serving: { [.linux] },
                                     write: { try r.write($0) },
                                     sleep: { d in r.slept(d); try await Task.sleep(for: .milliseconds(2)) })
        let task = Task { await writer.run() }
        #expect(await eventually { r.writes.count >= 1 && r.sleeps.count >= 4 })
        task.cancel(); await task.value
        #expect(Array(r.sleeps.prefix(4)) == [.seconds(15), .seconds(30), .seconds(60), .seconds(60)])
    }

    @Test func retryDelayIsCapped() {
        #expect(HeartbeatWriter.retryDelay(afterFailures: 1) == 15)
        #expect(HeartbeatWriter.retryDelay(afterFailures: 4) == 120)
        #expect(HeartbeatWriter.retryDelay(afterFailures: 5) == 240)
        #expect(HeartbeatWriter.retryDelay(afterFailures: 6) == 300)
        #expect(HeartbeatWriter.retryDelay(afterFailures: 50) == 300)
    }
}
