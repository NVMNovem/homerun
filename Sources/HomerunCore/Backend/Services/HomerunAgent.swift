import Foundation

/// The agent's logic behind its XPC interface: settings, the credential, and the pool's
/// lifecycle. Platform seams are injected, so all of it is tested on Linux; homerund wires the
/// Keychain, Containerization helpers and XPC around it.
public actor HomerunAgent: AgentConnection {
    public struct Dependencies: Sendable {
        public var configurationFile: ConfigurationFile
        public var credentials: any CredentialStore
        public var host: any VirtualMachineHost
        public var budget: MemoryBudget
        public var machineID: String
        /// Builds the registry for the chosen source. The token path uses ``GitHubClient``.
        public var makeRegistry: @Sendable (RunnerSource, any CredentialStore, @escaping @Sendable (Date) -> Void) -> any RunnerRegistry
        public var facts: @Sendable () -> SystemFacts
        public var readLog: @Sendable (String?, Int) throws -> String
        /// Which Homerun service this Mac is signed in to. Nil: the token path only.
        public var serviceAccountFile: ServiceAccountFile?
        /// For the device flow and signing out.
        public var transport: any HTTPTransport
        public var log: @Sendable (String) -> Void
        public var sleep: RunnerPool.Sleep
        /// Where and how environment images are built. Nil: this agent does not build images.
        public var imageBuild: ImageBuildSetup?
        /// Opens the Homerun service's job-event WebSocket. Nil: no pushed events (polling only).
        public var eventSockets: (any EventSocketConnector)?
        /// Build caches, for their sizes and clearing them. Nil: this agent has none.
        public var caches: CacheStore?
        /// Holds off idle sleep (true) or lets the Mac sleep again (false). M3.1.
        public var keepAwake: @Sendable (Bool) -> Void

        public init(configurationFile: ConfigurationFile, credentials: any CredentialStore, host: any VirtualMachineHost,
                    budget: MemoryBudget, machineID: String,
                    makeRegistry: @escaping @Sendable (RunnerSource, any CredentialStore, @escaping @Sendable (Date) -> Void) -> any RunnerRegistry = HomerunAgent.defaultRegistry,
                    facts: @escaping @Sendable () -> SystemFacts, readLog: @escaping @Sendable (String?, Int) throws -> String,
                    serviceAccountFile: ServiceAccountFile? = nil, transport: any HTTPTransport = URLSessionTransport(),
                    log: @escaping @Sendable (String) -> Void = { _ in },
                    sleep: @escaping RunnerPool.Sleep = { try await Task.sleep(for: $0) },
                    imageBuild: ImageBuildSetup? = nil, eventSockets: (any EventSocketConnector)? = nil,
                    caches: CacheStore? = nil, keepAwake: @escaping @Sendable (Bool) -> Void = { _ in }) {
            self.keepAwake = keepAwake
            self.caches = caches
            self.imageBuild = imageBuild
            self.eventSockets = eventSockets
            self.configurationFile = configurationFile
            self.credentials = credentials
            self.host = host
            self.budget = budget
            self.machineID = machineID
            self.makeRegistry = makeRegistry
            self.facts = facts
            self.readLog = readLog
            self.serviceAccountFile = serviceAccountFile
            self.transport = transport
            self.log = log
            self.sleep = sleep
        }
    }

    public static let defaultRegistry: @Sendable (RunnerSource, any CredentialStore, @escaping @Sendable (Date) -> Void) -> any RunnerRegistry = { source, credentials, onExpiry in
        switch source {
        case .token:
            return GitHubClient(credential: {
                guard let token = try credentials.token() else { throw HomerunError.noCredentials }
                return token
            }, onTokenExpiry: onExpiry)
        case let .service(url):
            return HomerunServiceClient(baseURL: url, session: {
                guard let session = try credentials.serviceSession() else { throw HomerunError.noCredentials }
                return session
            })
        }
    }

    public struct ImageBuildSetup: Sendable {
        public var paths: ImageBuilder.Paths
        public var backend: any ImageBuildBackend

        public init(paths: ImageBuilder.Paths, backend: any ImageBuildBackend) {
            self.paths = paths
            self.backend = backend
        }
    }

    private let deps: Dependencies
    private var builder: ImageBuilder?
    private var pool: RunnerPool?
    private var poolTask: Task<Void, Never>?
    private var events: JobEventStream?
    private var eventsTask: Task<Void, Never>?
    private var lastProblem: String?
    private var tokenExpiry: Date?
    private var pendingSignIn: PendingSignIn?
    private var power = PowerState()
    private var servingDecision = ServingPolicy.decide(PowerState())
    private var runnerUpdateTask: Task<Void, Never>?
    private var keepingAwake = false

    private struct PendingSignIn {
        var signIn: ServiceSignIn
        var deviceCode: Redacted<String>
        var interval: Int
    }

    public init(_ dependencies: Dependencies) { deps = dependencies }

    // MARK: AgentConnection

    public func status() async throws -> RunnerPoolStatus {
        var status: RunnerPoolStatus
        if let pool {
            status = await pool.status
            if let expiry = tokenExpiry, let warning = TokenExpiry.warning(expiresAt: expiry) { status.warnings.append(warning) }
        } else {
            status = RunnerPoolStatus(serving: false, budgetBytes: deps.budget.budgetBytes, problem: lastProblem)
        }
        if let builder {
            status.builds = await builder.status
            status.kernelProgress = await builder.kernelProgress
        }
        if let caches = deps.caches, let configuration = try? deps.configurationFile.load() {
            status.caches = caches.allocatedBytes(configuration.environments.map(\.name), configured: configuration.cacheDirectory)
        }
        return status
    }

    public func start() async throws {
        guard poolTask == nil else { return }
        guard let configuration = try deps.configurationFile.load() else {
            throw fail("Nothing is set up yet. Run `homerun setup`.")
        }
        if let problem = ConfigurationFile.problem(in: configuration) { throw fail("Invalid configuration: \(problem)") }
        let source: RunnerSource, registry: any RunnerRegistry
        do { (source, registry) = try currentRegistry() } catch { throw fail("\(error)") }
        let facts = deps.facts
        let pool = RunnerPool(configuration: configuration, registry: registry, host: deps.host, budget: deps.budget,
                              machineID: deps.machineID, sleep: deps.sleep, log: deps.log,
                              freeDiskBytes: { facts().freeDiskBytes })
        self.pool = pool
        lastProblem = nil
        await applyPower()
        deps.log("serving \(configuration.scope.targets.map(\.description).joined(separator: ", ")) via \(source == .token ? "token" : "Homerun service")")
        poolTask = Task { [weak self] in
            await pool.run()
            await self?.poolEnded()
        }
        if case let .service(url) = source { startEvents(service: url, configuration: configuration, pool: pool) }
        startRunnerUpdateChecks()
        _ = imageBuilder()   // cleans up after an interrupted build
        // An environment whose image was never built (the first run) gets one now.
        await startBuilds(configuration.environments.filter { $0.recipe != nil && !$0.hasImage })
    }

    // MARK: Power and heat (M3.1)

    /// The Mac's power or thermal state changed, or it is about to sleep or just woke. Returns once
    /// the pool has paused or resumed, so a sleep notification can wait for the routing variable
    /// and heartbeat to say "away" before it lets the Mac sleep.
    public func powerChanged(_ state: PowerState) async {
        power = state
        await applyPower()
    }

    /// Pauses or resumes for the power state as it is and the battery setting as it is set now.
    private func applyPower() async {
        let servesOnBattery = ((try? deps.configurationFile.load()) ?? nil)?.servesOnBattery == true
        let decision = ServingPolicy.decide(power, servesOnBattery: servesOnBattery)
        let before = servingDecision
        servingDecision = decision
        if decision.pauseReason != before.pauseReason {
            deps.log(decision.pauseReason.map { "power: \($0)" } ?? "power: taking jobs again")
        }
        await pool?.setPaused(decision.pauseReason)
        applyKeepAwake()
    }

    /// Keeps the Mac awake while a pool serves and the power state allows it.
    private func applyKeepAwake() {
        let wanted = pool != nil && servingDecision.keepAwake
        guard wanted != keepingAwake else { return }
        keepingAwake = wanted
        deps.keepAwake(wanted)
    }

    public func stop(drain: Bool) async throws {
        guard let task = poolTask, let pool else { return }
        // Stopping on purpose: `bye` first, so the watchdog does not route jobs around this Mac.
        await events?.stop()
        if drain { await pool.drain() } else { task.cancel() }
        await task.value
    }

    public func configuration() async throws -> PoolConfiguration? { try deps.configurationFile.load() }

    public func setConfiguration(_ configuration: PoolConfiguration) async throws {
        if let problem = ConfigurationFile.problem(in: configuration) { throw HomerunError.invalidConfiguration(problem) }
        let previous = try? deps.configurationFile.load()
        // A newly chosen cache folder must be there. One chosen before may be on a volume that is
        // not connected right now; other changes still go through.
        if let folder = configuration.cacheDirectory, folder != previous?.cacheDirectory {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw HomerunError.invalidConfiguration("the cache folder \(folder) is not there")
            }
        }
        try deps.configurationFile.save(configuration)
        if configuration.servesOnBattery != previous?.servesOnBattery { await applyPower() }
        pruneImages(configuration.environments)
        pruneCaches(from: previous, to: configuration)
        // Environments that are new, have no image, or whose recipe changed get a build.
        await startBuilds(configuration.environments.filter { environment in
            guard environment.recipe != nil else { return false }
            let before = previous?.environments.first { $0.name == environment.name }
            return !environment.hasImage || before?.recipe != environment.recipe
        })
        guard poolTask != nil, let pool else { return }
        var same = configuration
        same.environments = previous?.environments ?? []
        same.cacheDirectory = previous?.cacheDirectory
        same.servesOnBattery = previous?.servesOnBattery
        if let previous, same == previous {
            // Only environments (or the cache folder or battery setting) changed: no restart.
            await pool.update(environments: configuration.environments)
        } else {
            // A running pool keeps its other settings; restart it. Running jobs finish first.
            try await stop(drain: true)
            try await start()
        }
    }

    // MARK: Images

    /// Builds `environment`'s image again from its recipe, in the background.
    public func buildImage(environment name: String) async throws {
        guard let environment = try deps.configurationFile.load()?.environments.first(where: { $0.name == name }) else {
            throw HomerunError.invalidConfiguration("there is no environment \(name)")
        }
        guard environment.recipe != nil else {
            throw HomerunError.refused("The \(name) image was made outside Homerun, so Homerun cannot rebuild it.")
        }
        guard let builder = imageBuilder() else { throw HomerunError.refused("This agent cannot build images.") }
        await builder.build(environment)
    }

    public func cancelImageBuild(environment name: String) async throws {
        await builder?.cancel(name)
    }

    public func installKernel() async throws {
        guard let builder = imageBuilder() else { throw HomerunError.refused("This agent cannot download the kernel.") }
        try await builder.installKernel()
    }

    // MARK: Runner updates (M3.3)

    /// Rebuilds every environment that follows the latest GitHub runner when a newer one is out.
    /// Returns the environments it started building.
    @discardableResult
    public func checkRunnerUpdates() async -> [String] {
        guard let backend = deps.imageBuild?.backend,
              let environments = try? deps.configurationFile.load()?.environments else { return [] }
        let latest: String
        do { latest = try await backend.latestRunnerVersion() } catch {
            deps.log("could not check for a newer GitHub runner: \(error)")
            return []
        }
        let outdated = RunnerUpdate.outdated(environments, latest: latest)
        guard !outdated.isEmpty else { return [] }
        deps.log("GitHub runner \(latest) is out: rebuilding \(outdated.joined(separator: ", "))")
        await startBuilds(environments.filter { outdated.contains($0.name) })
        return outdated
    }

    /// Checks once soon after the first start, then daily, for as long as the agent runs.
    private func startRunnerUpdateChecks() {
        guard runnerUpdateTask == nil, deps.imageBuild != nil else { return }
        let sleep = deps.sleep
        runnerUpdateTask = Task { [weak self] in
            var delay = RunnerUpdate.firstCheckSeconds
            while !Task.isCancelled {
                do { try await sleep(.seconds(delay)) } catch { return }
                guard let self else { return }
                await self.checkRunnerUpdates()
                delay = RunnerUpdate.checkIntervalSeconds
            }
        }
    }

    private func startBuilds(_ environments: [RunnerEnvironment]) async {
        guard !environments.isEmpty, let builder = imageBuilder() else { return }
        for environment in environments where !(await builder.isBuilding(environment.name)) {
            await builder.build(environment)
        }
    }

    private func imageBuilder() -> ImageBuilder? {
        if let builder { return builder }
        guard let setup = deps.imageBuild else { return nil }
        // Nothing builds yet, so whatever is here is from an agent that died during a build. A macOS
        // build can leave tens of GB.
        try? FileManager.default.removeItem(at: setup.paths.builds)
        let facts = deps.facts
        let made = ImageBuilder(
            paths: setup.paths, backend: setup.backend,
            hooks: .init(
                reserve: { [weak self] bytes, os in await self?.reserveForBuild(bytes, os: os) ?? false },
                release: { [weak self] in await self?.releaseBuildReservation() },
                finished: { [weak self] name, rootfs, built in
                    guard let self else { throw CancellationError() }
                    return try await self.imageBuilt(name, rootfs: rootfs, built: built)
                },
                freeDiskBytes: { facts().freeDiskBytes }),
            sleep: deps.sleep, log: deps.log)
        builder = made
        return made
    }

    private func reserveForBuild(_ bytes: UInt64, os: RunnerOS) async -> Bool {
        if let pool { return await pool.reserve(bytes, os: os) }
        return deps.budget.fits(bytes, alreadyUsed: 0)
    }

    private func releaseBuildReservation() async {
        await pool?.releaseReservation()
    }

    /// A build finished: new jobs use the new image, running jobs keep theirs.
    private func imageBuilt(_ name: String, rootfs: String, built: BuiltImage) async throws -> [RunnerEnvironment] {
        guard var configuration = try deps.configurationFile.load(),
              let index = configuration.environments.firstIndex(where: { $0.name == name }) else {
            throw HomerunError.refused("The \(name) environment was removed while its image was built.")
        }
        let old = configuration.environments[index].rootfs
        configuration.environments[index].previousRootfs = old.isEmpty ? nil : old
        configuration.environments[index].rootfs = rootfs
        configuration.environments[index].built = built
        try deps.configurationFile.save(configuration)
        await pool?.update(environments: configuration.environments)
        pruneImages(configuration.environments)
        // A new image (another Swift, other packages) starts with an empty cache.
        clearCache(name, configured: configuration.cacheDirectory)
        deps.log("\(name) now uses \(URL(fileURLWithPath: rootfs).lastPathComponent)")
        return configuration.environments
    }

    /// Deletes built images no environment uses any more (``ImageRetention``), unused Xcode archives,
    /// and macOS itself once no environment runs it. Only Homerun's own directories are touched.
    private func pruneImages(_ environments: [RunnerEnvironment]) {
        guard let directory = deps.imageBuild?.paths.images,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let files = names.filter(ImageRetention.isImage).map { directory.appendingPathComponent($0).path }
        var removable = ImageRetention.removable(files: files, environments: environments)
        if let paths = deps.imageBuild?.paths { removable += XcodeArchive.unused(in: paths.xcode, environments: environments) }
        if !environments.contains(where: { $0.os == .macOS }) {
            removable += names.map { directory.appendingPathComponent($0).path }.filter { MacBaseImage(path: $0) != nil }
            if let downloads = deps.imageBuild?.paths.downloads {
                removable += ((try? FileManager.default.contentsOfDirectory(atPath: downloads.path)) ?? [])
                    .filter { $0.contains(".ipsw") }.map { downloads.appendingPathComponent($0).path }
            }
        }
        for file in removable {
            do {
                try FileManager.default.removeItem(atPath: file)
                deps.log("removed the unused image \(URL(fileURLWithPath: file).lastPathComponent)")
            } catch { deps.log("could not remove \(file): \(error)") }
        }
    }

    // MARK: Caches

    public func clearCache(environment name: String) async throws {
        guard let caches = deps.caches else { throw HomerunError.refused("This agent has no build caches.") }
        let configuration = try deps.configurationFile.load()
        guard configuration?.environments.contains(where: { $0.name == name }) == true else {
            throw HomerunError.invalidConfiguration("there is no environment \(name)")
        }
        try caches.clear(name, configured: configuration?.cacheDirectory)
        deps.log("cleared the \(name) build cache")
    }

    private func clearCache(_ name: String, configured: String?) {
        guard let caches = deps.caches else { return }
        do { try caches.clear(name, configured: configured) } catch { deps.log("could not clear the \(name) build cache: \(error)") }
    }

    /// Caches nothing uses any more: of removed environments, of environments that turned their
    /// cache off, and all of them in the old folder when the person chose another one.
    private func pruneCaches(from previous: PoolConfiguration?, to configuration: PoolConfiguration) {
        guard let caches = deps.caches, let previous else { return }
        if previous.cacheDirectory != configuration.cacheDirectory {
            caches.clearAll(configured: previous.cacheDirectory)
            deps.log("build caches moved to \(caches.directory(configured: configuration.cacheDirectory).path); the old ones are removed")
            return
        }
        for old in previous.environments {
            let now = configuration.environments.first { $0.name == old.name }
            if now == nil || (old.usesCache && now?.usesCache == false) {
                clearCache(old.name, configured: configuration.cacheDirectory)
            }
        }
    }

    public func setToken(_ token: Redacted<String>) async throws {
        try deps.credentials.setToken(token)
        tokenExpiry = nil
        deps.log("token replaced")
    }

    public func startServiceSignIn(service: URL) async throws -> ServiceSignIn {
        try ServiceAccount.validate(service)
        guard deps.serviceAccountFile != nil else { throw HomerunError.refused("This agent cannot keep a Homerun service sign-in.") }
        let started = try await ServiceDeviceFlow(baseURL: service, transport: deps.transport).start()
        pendingSignIn = PendingSignIn(signIn: started.signIn, deviceCode: started.deviceCode, interval: started.interval)
        deps.log("sign-in to \(service.host ?? "?") started")
        return started.signIn
    }

    public func finishServiceSignIn() async throws -> String {
        guard var pending = pendingSignIn else { throw HomerunError.refused("No sign-in is in progress. Run `homerun sign-in`.") }
        let flow = ServiceDeviceFlow(baseURL: pending.signIn.service, transport: deps.transport)
        while true {
            if Date() >= pending.signIn.expiresAt {
                pendingSignIn = nil
                throw HomerunError.refused("The sign-in code expired. Run `homerun sign-in` again.")
            }
            try await deps.sleep(.seconds(pending.interval))
            // A newer `homerun sign-in` replaced this one.
            guard pendingSignIn?.deviceCode.value == pending.deviceCode.value else {
                throw HomerunError.refused("A newer sign-in replaced this one.")
            }
            let poll: ServiceDeviceFlow.Poll
            do { poll = try await flow.poll(deviceCode: pending.deviceCode, machine: deps.machineID) } catch {
                pendingSignIn = nil
                throw error
            }
            switch poll {
            case .pending: continue
            case let .slowDown(interval):
                pending.interval = interval
                pendingSignIn?.interval = interval
            case let .complete(login, session):
                pendingSignIn = nil
                try deps.credentials.setServiceSession(session)
                try deps.serviceAccountFile?.save(ServiceAccount(service: pending.signIn.service, login: login))
                deps.log("signed in to \(pending.signIn.service.host ?? "?") as \(login)")
                try await restartIfServing()
                return login
            }
        }
    }

    public func signOutOfService() async throws {
        pendingSignIn = nil
        let account = try deps.serviceAccountFile?.load()
        if let account, let session = try deps.credentials.serviceSession() {
            do { try await ServiceDeviceFlow(baseURL: account.service, transport: deps.transport).signOut(session: session) } catch {
                deps.log("the service did not confirm the sign-out: \(error)")
            }
        }
        try deps.credentials.setServiceSession(nil)
        try deps.serviceAccountFile?.save(nil)
        deps.log("signed out of the Homerun service")
        try await restartIfServing()
    }

    public func systemFacts() async throws -> SystemFacts {
        var facts = deps.facts()
        facts.agentBuild = BuildInfo.current.description
        facts.agentBundle = Bundle.main.bundlePath
        let configuration = try? deps.configurationFile.load()
        if let configuration {
            facts.configurationProblem = ConfigurationFile.problem(in: configuration)
            facts.servesOnBattery = configuration.servesOnBattery
            facts.needsRosetta = configuration.environments.contains { $0.arch == .x64 }
            facts.environments = Dictionary(configuration.environments.map {
                ($0.name, $0.hasImage && FileManager.default.fileExists(atPath: $0.rootfs))
            }, uniquingKeysWith: { a, _ in a })
        } else {
            facts.configurationProblem = "Nothing is set up yet. Run `homerun setup`."
            facts.environments = [:]
        }
        let account = (try? deps.serviceAccountFile?.load()) ?? nil
        let hasSession = account != nil && ((try? deps.credentials.serviceSession()) ?? nil) != nil
        let hasToken = ((try? deps.credentials.token()) ?? nil) != nil
        facts.credential = hasSession ? .service : hasToken ? .token : .none
        facts.serviceAccount = hasSession ? account : nil
        facts.tokenExpiresAt = tokenExpiry
        facts.agentReachable = true
        return facts
    }

    public func logs(runner: String?, lines: Int) async throws -> String {
        if let runner, runner.contains("/") || runner.hasPrefix(".") {
            throw HomerunError.invalidConfiguration("not a runner name: \(runner)")
        }
        return try deps.readLog(runner, lines)
    }

    // MARK: Private

    /// GitHub access as set up now: the service session, else the token.
    private func currentRegistry() throws -> (RunnerSource, any RunnerRegistry) {
        let source = try RunnerSource.select(serviceURL: try deps.serviceAccountFile?.load()?.service,
                                             hasServiceSession: (try deps.credentials.serviceSession()) != nil,
                                             hasToken: (try deps.credentials.token()) != nil)
        return (source, deps.makeRegistry(source, deps.credentials) { [weak self] date in
            Task { await self?.noteTokenExpiry(date) }
        })
    }

    // MARK: Setup pickers

    public func accounts() async throws -> [AccountChoice] { try await currentRegistry().1.accounts() }

    public func runnerGroups(organization: String) async throws -> [RunnerGroupFacts] {
        try await currentRegistry().1.runnerGroups(organization: organization)
    }

    public func repositories(owner: String) async throws -> [RepositoryChoice] {
        try await currentRegistry().1.repositories(owner: owner)
    }

    private func fail(_ text: String) -> HomerunError {
        lastProblem = text
        return HomerunError.refused(text)
    }

    private func noteTokenExpiry(_ date: Date) { tokenExpiry = date }

    /// A running pool keeps the registry it started with; restart it so a new credential applies.
    /// Running jobs finish first.
    /// Job events and heartbeats over the Homerun service's WebSocket (M3.6), next to the pool.
    private func startEvents(service: URL, configuration: PoolConfiguration, pool: RunnerPool) {
        guard let connector = deps.eventSockets else { return }
        let credentials = deps.credentials, machineID = deps.machineID
        let stream = JobEventStream(
            serviceURL: service,
            session: {
                guard let session = try credentials.serviceSession() else { throw HomerunError.noCredentials }
                return session
            },
            connector: connector,
            hello: {
                JobEventFrame.Hello(mac: machineID, targets: configuration.scope.targets,
                                    variable: configuration.fallbackVariable, serving: await pool.status.serving)
            },
            handlers: .init(
                onJob: { frame in
                    guard let job = frame.queuedJob else { return }
                    await pool.jobEvent(job, action: frame.action)
                },
                onWelcome: { welcome in
                    guard !welcome.fallback_active.isEmpty else { return }
                    await pool.takeBackVariable(at: welcome.fallback_active)
                },
                onConnection: { connected in await pool.setEventsConnected(connected) },
                serving: { await pool.status.serving }),
            sleep: deps.sleep, log: deps.log)
        events = stream
        eventsTask = Task { await stream.run() }
    }

    private func restartIfServing() async throws {
        guard poolTask != nil else { return }
        try await stop(drain: true)
        try await start()
    }

    private func poolEnded() {
        poolTask = nil
        pool = nil
        applyKeepAwake()
        if let events { Task { await events.stop() } }
        eventsTask?.cancel()
        events = nil
        eventsTask = nil
        deps.log("stopped serving")
    }
}
