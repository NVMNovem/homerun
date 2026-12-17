import ArgumentParser
import Foundation
import HomerunCore

struct Status: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show what the agent is doing.")

    @Flag(help: "Print JSON.") var json = false

    func run() async throws {
        let env = CLIEnvironment.current
        let status: RunnerPoolStatus
        do { status = try await env.connection.status() } catch {
            throw fail("the agent is not reachable (\(error)). Try `homerun doctor`.")
        }
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            env.output.line(String(decoding: try encoder.encode(status), as: UTF8.self))
            return
        }
        for line in Self.render(status) { env.output.line(line) }
    }

    static func render(_ s: RunnerPoolStatus, now: Date = Date()) -> [String] {
        var lines = [s.serving ? "Serving. \(s.busyCount) of \(s.runners.count) runner(s) busy." : "Not serving."]
        lines.append("Memory: \(describe(s.usedBytes)) of \(describe(s.budgetBytes)) committed to jobs.")
        if let paused = s.paused { lines.append("Paused: \(paused) Running jobs finish.") }
        if let problem = s.problem { lines.append("Problem: \(problem)") }
        for w in s.warnings { lines.append("Warning: \(w)") }
        for r in s.runners {
            let minutes = Int(now.timeIntervalSince(r.startedAt) / 60)
            let job = r.job.map { "  job \"\($0)\"" } ?? ""
            lines.append("  \(r.name)  \(r.state.rawValue)  \(r.environment)  \(r.target)  \(minutes) min\(job)")
            if let d = r.details {
                lines.append("    \(d.summary)")
                if let url = d.runURL { lines.append("    \(url.absoluteString)") }
            }
        }
        if !s.recentJobs.isEmpty {
            lines.append("Recent jobs:")
            for j in s.recentJobs.prefix(5) {
                let what = j.details.map { "  \($0.summary)" } ?? ""
                lines.append("  \(j.result)  \"\(j.job)\"\(what)")
            }
        }
        return lines
    }
}

struct Start: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Start serving.")
    func run() async throws {
        let env = CLIEnvironment.current
        try await ensureAgent(env)
        do { try await env.connection.start() } catch { throw fail("\(error)") }
        env.output.line("Serving.")
    }
}

struct Stop: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Stop serving. Running jobs finish first unless --now.")
    @Flag(help: "Stop running jobs too (GitHub reports them as failed).") var now = false
    func run() async throws {
        let env = CLIEnvironment.current
        do { try await env.connection.stop(drain: !now) } catch { throw fail("\(error)") }
        env.output.line(now ? "Stopped." : "Stopping after running jobs finish.")
    }
}
