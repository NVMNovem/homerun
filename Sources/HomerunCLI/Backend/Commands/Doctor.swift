import ArgumentParser
import Foundation
import HomerunCore

struct Doctor: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Check this Mac, the agent and GitHub access.")

    func run() async throws {
        let env = CLIEnvironment.current
        var facts: SystemFacts
        do { facts = try await env.connection.systemFacts() } catch {
            facts = env.localFacts()
            facts.agentReachable = false
        }
        let checks = HomerunCore.Doctor.check(facts, client: env.client)
        for c in checks {
            let mark = switch c.outcome { case .ok: "ok  "; case .warning: "warn"; case .failure: "FAIL" }
            env.output.line("\(mark)  \(c.name): \(c.detail)")
        }
        if checks.contains(where: { $0.outcome == .failure }) { throw ExitCode.failure }
    }
}

struct Logs: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show the agent's log, or one runner's output.")
    @Argument(help: "Runner name (from `homerun status`). Omit for the agent's log.") var runner: String?
    @Option(name: [.customShort("n"), .long], help: "Number of lines.") var lines = 100
    func run() async throws {
        let env = CLIEnvironment.current
        do { env.output.line(try await env.connection.logs(runner: runner, lines: lines)) } catch {
            throw fail("\(error)")
        }
    }
}

struct Environments: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List environments and their image builds (change them in the Homerun app).")
    func run() async throws {
        let env = CLIEnvironment.current
        guard let configuration = try await env.connection.configuration() else {
            throw fail("nothing is set up yet. Run `homerun setup`.")
        }
        let facts = try? await env.connection.systemFacts()
        let builds = (try? await env.connection.status())?.builds ?? []
        for e in configuration.environments {
            let present = facts?.environments[e.name].map { $0 ? "" : (e.hasImage ? "  (image missing)" : "  (not built yet)") } ?? ""
            env.output.line("\(e.name)\(e.isDefault ? " (default)" : "")  \(e.os.label) \(e.arch.label)  "
                + "\(e.cpus) CPUs, \(describe(e.memoryBytes))  label \(e.label)\(present)")
            if let recipe = e.recipe {
                let swift = recipe.swiftVersions.isEmpty ? "no Swift" : "Swift " + recipe.swiftVersions.joined(separator: ", ")
                env.output.line("  recipe: \(swift)\(recipe.aptPackages.isEmpty ? "" : ", packages " + recipe.aptPackages.joined(separator: " "))\(recipe.script.isEmpty ? "" : ", your script")")
            }
            if let built = e.built {
                env.output.line("  built: runner \(built.runnerVersion), \(describe(built.allocatedBytes)) on disk, \(built.builtAt.formatted(date: .abbreviated, time: .shortened))")
            }
            if e.hasImage { env.output.line("  image: \(e.rootfs)") }
            if let build = builds.first(where: { $0.environment == e.name }) {
                env.output.line("  build: \(build.phase.rawValue)\(build.detail.map { ", \($0)" } ?? "")  (homerun logs \(ImageBuild.logName(e.name)))")
            }
        }
    }
}
