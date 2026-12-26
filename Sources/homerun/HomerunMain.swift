// homerun: the command line tool. Ships inside Homerun.app (Contents/MacOS/homerun); every
// command goes to homerund over XPC.

import ArgumentParser
import Foundation
import HomerunCLI
import HomerunCore
import HomerunMac

struct LaunchAgentService: AgentService {
    let registration = LaunchAgentRegistration()
    var isRegistered: Bool { registration.isRegistered }
    func register() throws { try registration.register() }
    func unregister() throws { try registration.unregister() }
    func openLoginItems() { registration.openLoginItems() }
}

@main
enum HomerunMain {
    /// Parsed and run by hand in an async function: from top-level code both
    /// `HomerunCommand.main()` and `run()` resolved to their synchronous overloads, which print
    /// usage instead of running the async subcommands.
    static func main() async {
        CLIEnvironment.current = CLIEnvironment(
            connection: XPCAgentConnection(), service: LaunchAgentService(),
            localFacts: { MacSystemFacts.gather(paths: .standard) },
            openURL: { url in
                let open = Process()
                open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                open.arguments = [url.absoluteString]
                try? open.run()
            },
            xcodeFolder: HomerunPaths.standard.xcode,
            client: .current)
        do {
            var command = try HomerunCommand.parseAsRoot()
            if var asyncCommand = command as? AsyncParsableCommand {
                try await asyncCommand.run()
            } else {
                try command.run()
            }
        } catch {
            HomerunCommand.exit(withError: error)
        }
    }
}
