import Foundation

/// Reads the Actions runner's console output line by line and reports what matters to the pool.
/// The runner prints, for example:
///
///     √ Connected to GitHub
///     2026-12-03 20:14:05Z: Listening for Jobs
///     2026-12-03 20:14:09Z: Running job: build
///     homerun-job  vdk/app  CI  main    abc1234  push  https://github.com/vdk/app/actions/runs/1/attempts/1   (tab-separated, from the VM's job-started hook)
///     2026-12-03 20:14:21Z: Job build completed with result: Succeeded
///
/// Busy detection from this output is immediate, unlike asking GitHub every few seconds.
public struct RunnerOutputParser: Sendable {
    private var buffer = ""

    public init() {}

    /// Feeds a chunk of output (any split) and returns the events of every line it completes.
    public mutating func feed(_ chunk: String) -> [MachineEvent] {
        buffer += chunk
        var events: [MachineEvent] = []
        while let newline = buffer.firstIndex(where: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
            let line = String(buffer[..<newline])
            buffer.removeSubrange(...newline)
            if let event = Self.event(in: line) { events.append(event) }
        }
        // A runner never prints a line this long; do not grow without bound on garbage.
        if buffer.count > 8192 { buffer = String(buffer.suffix(1024)) }
        return events
    }

    public static func event(in line: String) -> MachineEvent? {
        // First: a workflow or branch name may contain any of the phrases below.
        if let details = JobDetails.parse(line) { return .jobDetails(details) }
        if line.contains("Listening for Jobs") { return .listening }
        if let r = line.range(of: "Running job: ") {
            return .jobStarted(String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces))
        }
        if let r = line.range(of: "Job "), let c = line.range(of: " completed with result: "),
           r.upperBound <= c.lowerBound {
            return .jobFinished(String(line[c.upperBound...]).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }
}
