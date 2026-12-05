import ArgumentParser
import Foundation
import HomerunCore

struct Token: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Manage the fine-grained GitHub token.", subcommands: [Set.self])

    /// `homerun token set`: reads the token from the terminal (not echoed) or stdin, never from
    /// the command line, and hands it to the agent, which keeps it in the Keychain.
    struct Set: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Store a fine-grained token in the Keychain (read from the terminal or stdin).",
            discussion: """
                Permissions: organisation Self-hosted runners (read and write) and Variables (read and \
                write); repositories Administration (read and write), Actions (read), Variables (read \
                and write) and Metadata (read).
                """)

        func run() async throws {
            let env = CLIEnvironment.current
            guard let raw = env.secrets.readSecret(prompt: "GitHub token: ") else { throw fail("no token given") }
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { throw fail("no token given") }
            guard token.hasPrefix("github_pat_") || token.hasPrefix("ghp_") else {
                throw fail("that does not look like a GitHub token (github_pat_… or ghp_…)")
            }
            if token.hasPrefix("ghp_") {
                env.output.error("Note: this is a classic token. A fine-grained token limited to the repositories you serve is safer.")
            }
            try await env.connection.setToken(Redacted(token))
            env.output.line("Token stored in the Keychain.")
        }
    }
}
