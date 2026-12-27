// homerund: the per-user launch agent. The only process that registers runners or starts VMs;
// the app and the CLI ask it over XPC. launchd keeps it alive (KeepAlive) and restarts it within
// seconds after a crash; every start reconciles first (HomerunCore's Reconciler).

import Darwin
import Foundation
import HomerunCore
import HomerunMac

let paths = HomerunPaths.standard
let log = AgentLog(directory: paths.logs)

// One agent per user: a second one (or a foreground debug run) exits here.
let lock: AgentLock
do { lock = try AgentLock(path: paths.lock.path) } catch {
    log.write("\(error)")
    FileHandle.standardError.write(Data("homerund: \(error)\n".utf8))
    exit(75)
}

let budget = MemoryBudget(installedBytes: ProcessInfo.processInfo.physicalMemory,
                          performanceCores: MacSystemFacts.performanceCores)
let configurationFile = ConfigurationFile(url: paths.configuration)
let caches = CacheStore(defaultDirectory: paths.caches)
let host = HelperProcessHost(paths: .init(helper: paths.helper, kernel: paths.kernel, initfs: paths.initfs,
                                          vms: paths.vms, logs: paths.logs),
                             caches: caches,
                             cacheDirectory: { ((try? configurationFile.load()) ?? nil)?.cacheDirectory })
// Battery (unless allowed), heat and sleep pause serving; the Mac stays awake while it serves (M3.1).
let powerMonitor = PowerMonitor(log: log.write)
let agent = HomerunAgent(.init(
    configurationFile: configurationFile,
    credentials: KeychainCredentialStore(),
    host: host, budget: budget, machineID: MachineIdentity.current,
    facts: { MacSystemFacts.gather(paths: paths) },
    readLog: { runner, lines in try log.tail(runner: runner, lines: lines) },
    serviceAccountFile: ServiceAccountFile(url: paths.serviceAccount),
    log: log.write,
    imageBuild: .init(
        paths: .init(images: paths.images, downloads: paths.downloads, builds: paths.builds, logs: paths.logs,
                     kernel: paths.kernel, initfs: paths.initfs, store: paths.store, xcode: paths.xcode,
                     guestAgent: paths.guestAgent),
        backend: MacImageBuildBackend(paths: paths, host: host, log: log.write)),
    eventSockets: URLSessionEventSocketConnector(),
    caches: caches,
    keepAwake: { on in powerMonitor.setKeepAwake(on) }))
powerMonitor.start { state in await agent.powerChanged(state) }

let server = AgentXPCServer(agent: agent, log: log.write)
server.resume()
log.write("homerund started (pid \(getpid()), machine \(MachineIdentity.current), budget \(budget.budgetBytes / .gibibyte) GB)")

Task {
    do { try await InitFilesystem.ensure(paths: paths) } catch { log.write("could not prepare the init filesystem: \(error)") }
    // After a crash or a reboot, serve again if it was set up. Errors are in `homerun status`.
    if (try? await agent.configuration()) != nil {
        do { try await agent.start() } catch { log.write("not serving: \(error)") }
    }
}

// launchd stops us with SIGTERM (logout, unregister). Stop every VM and remove the runners first.
signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler {
    log.write("SIGTERM: stopping")
    Task {
        try? await agent.stop(drain: false)
        withExtendedLifetime(lock) {}
        exit(0)
    }
}
termination.resume()
dispatchMain()
