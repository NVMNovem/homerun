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

        public init(configurationFile: ConfigurationFile, credentials: any CredentialStore, host: any VirtualMachineHost,
                    budget: MemoryBudget, machineID: String,
                    makeRegistry: @escaping @Sendable (RunnerSource, any CredentialStore, @escaping @Sendable (Date) -> Void) -> any RunnerRegistry = HomerunAgent.defaultRegistry,
                    facts: @escaping @Sendable () -> SystemFacts, readLog: @escaping @Sendable (String?, Int) throws -> String,
                    serviceAccountFile: ServiceAccountFile? = nil, transport: any HTTPTransport = URLSessionTransport(),
                    log: @escaping @Sendable (String) -> Void = { _ in },
                    sleep: @escaping RunnerPool.Sleep = { try await Task.sleep(for: $0) }) {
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

    private let deps: Dependencies
    private var pool: RunnerPool?
    private var poolTask: Task<Void, Never>?
    private var lastProblem: String?
    private var tokenExpiry: Date?
    private var pendingSignIn: PendingSignIn?

    private struct PendingSignIn {
        var signIn: ServiceSignIn
        var deviceCode: Redacted<String>
        var interval: Int
    }

    public init(_ dependencies: Dependencies) { deps = dependencies }

    // MARK: AgentConnection

    public func status() async throws -> RunnerPoolStatus {
        if let pool {
            var status = await pool.status
            if let expiry = tokenExpiry, let warning = TokenExpiry.warning(expiresAt: expiry) { status.warnings.append(warning) }
            return status
        }
        return RunnerPoolStatus(serving: false, budgetBytes: deps.budget.budgetBytes, problem: lastProblem)
    }

    public func start() async throws {
        guard poolTask == nil else { return }
        guard let configuration = try deps.configurationFile.load() else {
            throw fail("Nothing is set up yet. Run `homerun setup`.")
        }
        if let problem = ConfigurationFile.problem(in: configuration) { throw fail("Invalid configuration: \(problem)") }
        let source: RunnerSource
        do {
            source = try RunnerSource.select(serviceURL: try deps.serviceAccountFile?.load()?.service,
                                             hasServiceSession: (try deps.credentials.serviceSession()) != nil,
                                             hasToken: (try deps.credentials.token()) != nil)
        } catch { throw fail("\(error)") }
        let registry = deps.makeRegistry(source, deps.credentials) { [weak self] date in
            Task { await self?.noteTokenExpiry(date) }
        }
        let pool = RunnerPool(configuration: configuration, registry: registry, host: deps.host, budget: deps.budget,
                              machineID: deps.machineID, sleep: deps.sleep, log: deps.log)
        self.pool = pool
        lastProblem = nil
        deps.log("serving \(configuration.scope.targets.map(\.description).joined(separator: ", ")) via \(source == .token ? "token" : "Homerun service")")
        poolTask = Task { [weak self] in
            await pool.run()
            await self?.poolEnded()
        }
    }

    public func stop(drain: Bool) async throws {
        guard let task = poolTask, let pool else { return }
        if drain { await pool.drain() } else { task.cancel() }
        await task.value
    }

    public func configuration() async throws -> PoolConfiguration? { try deps.configurationFile.load() }

    public func setConfiguration(_ configuration: PoolConfiguration) async throws {
        if let problem = ConfigurationFile.problem(in: configuration) { throw HomerunError.invalidConfiguration(problem) }
        try deps.configurationFile.save(configuration)
        // A running pool keeps its settings; restart it so the new ones apply. Running jobs finish.
        if poolTask != nil {
            try await stop(drain: true)
            try await start()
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
        let configuration = try? deps.configurationFile.load()
        if let configuration {
            facts.configurationProblem = ConfigurationFile.problem(in: configuration)
            facts.environments = Dictionary(configuration.environments.map {
                ($0.name, FileManager.default.fileExists(atPath: $0.rootfs))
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

    private func fail(_ text: String) -> HomerunError {
        lastProblem = text
        return HomerunError.refused(text)
    }

    private func noteTokenExpiry(_ date: Date) { tokenExpiry = date }

    /// A running pool keeps the registry it started with; restart it so a new credential applies.
    /// Running jobs finish first.
    private func restartIfServing() async throws {
        guard poolTask != nil else { return }
        try await stop(drain: true)
        try await start()
    }

    private func poolEnded() {
        poolTask = nil
        pool = nil
        deps.log("stopped serving")
    }
}
