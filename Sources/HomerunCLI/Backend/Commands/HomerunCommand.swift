import ArgumentParser
import Foundation
import HomerunCore

/// `homerun`: the command line tool for Homerun. Everything goes through the agent; environments
/// are read-only here because images are managed in the app.
public struct HomerunCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "homerun",
        abstract: "Self-hosted GitHub Actions runners on this Mac, one fresh VM per job.",
        version: BuildInfo.current.description,
        subcommands: [Setup.self, SignIn.self, SignOut.self, Token.self, Status.self, Start.self, Stop.self, Doctor.self, Logs.self, Agent.self, Route.self, CheckWorkflow.self,
                      Environments.self])

    public init() {}
}

func describe(_ bytes: UInt64) -> String {
    let gb = Double(bytes) / Double(UInt64.gibibyte)
    return gb == gb.rounded() ? "\(Int(gb)) GB" : String(format: "%.1f GB", gb)
}

/// Registers the agent with launchd when it is not yet, then waits until it answers: launchd starts
/// it within a second or two, and a call made before that fails with "not reachable".
func ensureAgent(_ env: CLIEnvironment, attempts: Int = 20, pause: Duration = .milliseconds(500)) async throws {
    guard !env.service.isRegistered else { return }
    do { try env.service.register() } catch { throw fail("could not register the agent with launchd: \(error)") }
    env.output.line("Registered the Homerun agent (it starts at login).")
    for attempt in 1...attempts {
        if (try? await env.connection.systemFacts()) != nil { return }
        if attempt < attempts { try await Task.sleep(for: pause) }
    }
    throw fail("the Homerun agent did not start. Try `homerun doctor`.")
}

/// Prints a failure the way a person reads it (no Swift error dump) and exits non-zero.
func fail(_ text: String) -> ExitCode {
    CLIEnvironment.current.output.error("homerun: \(text)")
    return ExitCode.failure
}
