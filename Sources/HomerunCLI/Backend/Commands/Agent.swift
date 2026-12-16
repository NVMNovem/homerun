import ArgumentParser
import Foundation
import HomerunCore

struct Agent: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Manage the background agent.", subcommands: [AgentReset.self])
}

/// Registers the agent again from this Homerun.app. launchd keeps running it from whichever copy
/// registered it first (an older build from source, say) until it is unregistered; the installer
/// runs this on every update.
struct AgentReset: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "reset",
        abstract: "Run the agent from this Homerun.app again. Running jobs stop.")

    func run() async throws {
        try await Self.reset(CLIEnvironment.current)
    }

    static func reset(_ env: CLIEnvironment, attempts: Int = 60, pause: Duration = .milliseconds(500)) async throws {
        // Unregistering stops the old agent (it removes its runners first); it may not be ours.
        try? env.service.unregister()
        try await Task.sleep(for: pause)
        do { try env.service.register() } catch { throw fail("could not register the agent with launchd: \(error)") }
        for attempt in 1...attempts {
            if let facts = try? await env.connection.systemFacts() {
                if let mismatch = env.client?.mismatch(facts) {
                    // launchd may still be stopping the old one; give it the remaining attempts.
                    if attempt < attempts { try await Task.sleep(for: pause); continue }
                    throw fail(mismatch)
                }
                env.output.line("The Homerun agent runs from this app (\(facts.agentBuild ?? "unknown build")).")
                return
            }
            if attempt < attempts { try await Task.sleep(for: pause) }
        }
        // Registered, but macOS did not start it: switching it off and on in Login Items does.
        env.service.openLoginItems()
        throw fail("macOS registered the agent but did not start it. Switch Homerun off and on again under System Settings, General, Login Items (opened for you), then run `homerun doctor`.")
    }
}
