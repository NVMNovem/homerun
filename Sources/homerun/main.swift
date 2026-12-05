// homerun: the command line tool. Ships inside Homerun.app (Contents/MacOS/homerun); every
// command goes to homerund over XPC.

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
await HomerunCommand.main()
