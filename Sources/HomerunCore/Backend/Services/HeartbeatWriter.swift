import Foundation

/// Writes the `HOMERUN_HEARTBEAT` variable every ``HeartbeatVariable/intervalSeconds`` while the
/// pool serves (M3.7, the token path's watchdog). When GitHub cannot be reached it retries sooner
/// at first and backs off to five minutes; meanwhile the heartbeat goes stale on its own and
/// workflows fall back to GitHub-hosted runners, which is the point.
public actor HeartbeatWriter {
    public typealias Write = @Sendable (Heartbeat) async throws -> Void

    private let variable: HeartbeatVariable
    private let serving: @Sendable () async -> [RunnerOS]
    private let write: Write
    private let now: @Sendable () -> Date
    private let sleep: RunnerPool.Sleep
    private let log: @Sendable (String) -> Void

    /// - Parameters:
    ///   - serving: the operating systems served right now; empty while draining.
    ///   - write: writes the value at every target; throws if any write failed.
    public init(variable: HeartbeatVariable, serving: @escaping @Sendable () async -> [RunnerOS],
                write: @escaping Write, now: @escaping @Sendable () -> Date = { Date() },
                sleep: @escaping RunnerPool.Sleep = { try await Task.sleep(for: $0) },
                log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.variable = variable
        self.serving = serving
        self.write = write
        self.now = now
        self.sleep = sleep
        self.log = log
    }

    /// Writes until the task is cancelled.
    public func run() async {
        var failures = 0
        while !Task.isCancelled {
            let heartbeat = Heartbeat(at: now(), os: await serving())
            do {
                try await write(heartbeat)
                if failures > 0 { log("\(variable.name) is written again") }
                failures = 0
            } catch {
                if Task.isCancelled { return }
                failures += 1
                // Once, not every retry: the log would fill up while GitHub is down.
                if failures == 1 { log("could not write \(variable.name): \(error); retrying with backoff") }
            }
            let delay = failures == 0 ? variable.intervalSeconds : Self.retryDelay(afterFailures: failures)
            do { try await sleep(.seconds(delay)) } catch { return }
        }
    }

    /// Seconds before the next try after `failures` failed writes in a row: 15, 30, 60, 120, then
    /// 300 at most.
    public static func retryDelay(afterFailures failures: Int) -> Int {
        min(300, 15 * (1 << min(max(failures, 1) - 1, 5)))
    }
}
