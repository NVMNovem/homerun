import ArgumentParser
import Foundation
import HomerunCore

/// `homerun route`: the workflow snippets that send jobs to this Mac while it serves and to
/// GitHub-hosted runners while it does not.
struct Route: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Show how a workflow falls back to GitHub-hosted runners when this Mac is away.")

    @Option(help: "The job's operating system: linux or macos.") var os: String = "linux"

    func validate() throws {
        guard ["linux", "macos"].contains(os.lowercased()) else { throw ValidationError("--os is linux or macos.") }
    }

    func run() async throws {
        let env = CLIEnvironment.current
        let runnerOS: RunnerOS = os.lowercased() == "macos" ? .macOS : .linux
        let configuration = try? await env.connection.configuration()
        let heartbeat = configuration?.heartbeatVariable
        let fallback = configuration?.fallbackVariable

        env.output.line("With the heartbeat (works with a token, no Homerun service needed):")
        if heartbeat == nil {
            env.output.line("  Not turned on: run `homerun setup` again with --heartbeat.")
        }
        env.output.line("")
        env.output.line(RouteSnippet.heartbeat(os: runnerOS, variable: heartbeat ?? HeartbeatVariable()))
        env.output.line("")
        env.output.line("The route job runs on GitHub-hosted (about one minute per run). See \(RouteSnippet.actionURL.absoluteString).")
        env.output.line("")
        env.output.line("With the routing variable only (no extra job; with a token it is not reset if this Mac crashes):")
        if fallback == nil {
            env.output.line("  Not turned on: run `homerun setup` again with --routing-variable.")
        }
        env.output.line("")
        env.output.line(RouteSnippet.plainVariable(fallback ?? FallbackVariable()))
    }
}
