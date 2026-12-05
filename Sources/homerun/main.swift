// homerun: the command line tool. Ships inside Homerun.app (Contents/MacOS/homerun); every
// command goes to homerund over XPC.

import ArgumentParser
import HomerunCLI
import HomerunCore
import HomerunMac

struct LaunchAgentService: AgentService {
    let registration = LaunchAgentRegistration()
    var isRegistered: Bool { registration.isRegistered }
    func register() throws { try registration.register() }
    func unregister() throws { try registration.unregister() }
}

CLIEnvironment.current = CLIEnvironment(
    connection: XPCAgentConnection(), service: LaunchAgentService(),
    localFacts: { MacSystemFacts.gather(paths: .standard) })
// Parsed and run by hand: in top-level code `HomerunCommand.main()` resolves to the synchronous
// overload, which cannot run async subcommands.
do {
    var command = try HomerunCommand.parseAsRoot()
    if var async = command as? AsyncParsableCommand { try await async.run() } else { try command.run() }
} catch {
    HomerunCommand.exit(withError: error)
}
