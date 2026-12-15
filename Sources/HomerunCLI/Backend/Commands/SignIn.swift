import ArgumentParser
import Foundation
import HomerunCore

/// `homerun sign-in`: signs this Mac in to a Homerun service with GitHub's device flow. Novem's
/// shared service by default; `--service` for your own. The agent runs the flow and keeps the
/// session; this command only shows the code and waits.
struct SignIn: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "sign-in",
        abstract: "Sign in to a Homerun service with GitHub (Novem's shared service by default).",
        discussion: """
            Shared service:   homerun sign-in
            Your own:         homerun sign-in --service https://homerun.example.com
            Install the Homerun GitHub App on the organisation or repositories you serve first.
            """)

    @Option(help: "Address of a self-hosted Homerun service (default: Novem's shared service).")
    var service: String?

    func validate() throws {
        if let service {
            guard let url = URL(string: service) else { throw ValidationError("\(service) is not a URL.") }
            do { try ServiceAccount.validate(url) } catch { throw ValidationError("\(error)") }
        }
    }

    func run() async throws {
        let env = CLIEnvironment.current
        let url = service.flatMap(URL.init(string:)) ?? ServiceAccount.sharedService
        if !env.service.isRegistered {
            do { try env.service.register() } catch { throw fail("could not register the agent with launchd: \(error)") }
        }
        let signIn: ServiceSignIn
        do { signIn = try await env.connection.startServiceSignIn(service: url) } catch { throw fail("\(error)") }
        env.output.line("Open \(signIn.verificationURI.absoluteString) and enter \(signIn.userCode)")
        env.openURL(signIn.verificationURI)
        env.output.line("Waiting for GitHub…")
        let login: String
        do { login = try await env.connection.finishServiceSignIn() } catch { throw fail("\(error)") }
        env.output.line("Signed in to \(url.host ?? url.absoluteString) as \(login).")
        if (try? await env.connection.configuration()) != nil {
            do { try await env.connection.start() } catch { throw fail("signed in, but not serving: \(error)") }
            env.output.line("Serving. See `homerun status`.")
        } else {
            env.output.line("Next: choose what to serve with `homerun setup`.")
        }
    }
}

/// `homerun sign-out`: ends the session on the service and forgets it on this Mac.
struct SignOut: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "sign-out", abstract: "Sign out of the Homerun service. A stored token stays.")

    func run() async throws {
        let env = CLIEnvironment.current
        do { try await env.connection.signOutOfService() } catch { throw fail("\(error)") }
        env.output.line("Signed out.")
    }
}
