import Foundation

/// Keeps this Mac serving GitHub Actions jobs, one fresh VM per job.
///
/// - **Organisations (warm).** Each environment keeps one idle runner registered in the runner
///   group. GitHub hands it a job directly, so nothing polls. When it turns busy, another idle one
///   is started if the memory budget allows.
/// - **Picked repositories (on demand).** Personal accounts have no runner groups, and a warm
///   runner per repository would cost one idle VM each. So the pool polls the repositories for
///   queued jobs and starts a runner for each job whose labels match.
///
/// **Budget.** A runner that is busy (or was started for a queued job) commits its VM's memory.
/// A new runner starts only if it fits in the budget next to the committed ones. When a warm runner
/// turns busy, idle runners that no longer fit are drained; that is safe because they are idle.
///
/// **macOS VMs.** At most two exist at once, idle ones and an image build included
/// (``MacVirtualMachineLimit``), next to the same memory budget Linux jobs use.
///
/// **Never touch a busy runner.** Idle runners are recycled after
/// ``PoolConfiguration/idleRecycleSeconds``; if GitHub cannot be asked, the runner counts as busy.
///
/// Before every registration the safety gate reads the repository or runner group again, so a
/// change on GitHub (a repository made public) stops serving it.
public actor RunnerPool {
    public typealias Sleep = @Sendable (Duration) async throws -> Void

    private var configuration: PoolConfiguration
    private let registry: any RunnerRegistry
    private let host: any VirtualMachineHost
    private let budget: MemoryBudget
    private let machineID: String
    private let sleep: Sleep
    private let log: @Sendable (String) -> Void
    private let onStatus: @Sendable (RunnerPoolStatus) -> Void
    private let freeDiskBytes: (@Sendable () -> UInt64)?

    private var live: [String: LiveRunner] = [:]
    /// Finished jobs, newest first.
    private var recentJobs: [FinishedJob] = []
    /// Queued job id → the runner started for it.
    private var dispatchedJobs: [Int: String] = [:]
    /// Queued jobs whose runner is being started right now (a poll and a pushed event may race).
    private var dispatching: Set<Int> = []
    /// Pushed job events arrive from the Homerun service; polling is then only a safety net.
    private var eventsConnected = false
    private var supervisors: [String: Task<Void, Never>] = [:]
    private var serving = false
    private var draining = false
    private var variableSet = false
    /// A runner listened once: the routing variable and the heartbeat say this Mac serves.
    private var announced = false
    private var heartbeatTask: Task<Void, Never>?
    /// Why no new jobs are taken for now (power, heat; M3.1). Nil: take jobs.
    private var pausedReason: String?
    private var problem: String?
    private var warnings: [String: String] = [:]
    private var changeWaiters: [CheckedContinuation<Void, Never>] = []
    /// Memory held for an image build VM; counts like a busy runner.
    private var reservedBytes: UInt64 = 0
    /// An image build has, or waits for, one of the macOS VM slots; no runner takes it meanwhile.
    private var buildWantsMacSlot = false
    /// macOS runners being registered: they have a slot before they are in `live`.
    private var launchingMacs = 0
    /// Per environment, how many warm runners in a row ended before they ever listened.
    private var failedStarts: [String: Int] = [:]

    private struct LiveRunner {
        var runner: JITRunner
        var environment: RunnerEnvironment
        var machine: (any RunningMachine)?
        var state: RunnerState
        /// Counts against the budget: busy, or started for a specific queued job.
        var committed: Bool
        var warm: Bool
        let startedAt: Date
        var job: String?
        var details: JobDetails?
        var jobStartedAt: Date?
        /// We asked it to stop, so its exit says nothing about whether it works.
        var stopRequested = false
        var listened = false
    }

    /// - Parameters:
    ///   - machineID: Short, stable id for this Mac and user; part of every runner name.
    ///   - sleep: Injected so tests do not wait. Must throw on cancellation, as `Task.sleep` does.
    ///   - log: Short human-readable lines. Never receives a credential.
    ///   - onStatus: A snapshot each time something changes, from the pool's isolation.
    public init(configuration: PoolConfiguration, registry: any RunnerRegistry, host: any VirtualMachineHost,
                budget: MemoryBudget, machineID: String,
                sleep: @escaping Sleep = { try await Task.sleep(for: $0) },
                log: @escaping @Sendable (String) -> Void = { _ in },
                onStatus: @escaping @Sendable (RunnerPoolStatus) -> Void = { _ in },
                freeDiskBytes: (@Sendable () -> UInt64)? = nil) {
        self.freeDiskBytes = freeDiskBytes
        self.configuration = configuration
        self.registry = registry
        self.host = host
        self.budget = budget
        self.machineID = machineID
        self.sleep = sleep
        self.log = log
        self.onStatus = onStatus
    }

    public var status: RunnerPoolStatus {
        RunnerPoolStatus(
            serving: serving,
            runners: live.values.sorted { $0.startedAt < $1.startedAt }.map {
                RunnerSnapshot(name: $0.runner.name, environment: $0.environment.name,
                               target: $0.runner.target.description, state: $0.state,
                               memoryBytes: $0.environment.memoryBytes, startedAt: $0.startedAt, job: $0.job,
                               details: $0.details, jobStartedAt: $0.jobStartedAt)
            },
            budgetBytes: budget.budgetBytes, usedBytes: committedBytes, problem: problem,
            warnings: warnings.keys.sorted().compactMap { warnings[$0] }, recentJobs: recentJobs,
            paused: pausedReason)
    }

    /// Takes new environment settings without a restart (a new image after a build, a new size,
    /// an added or removed environment). Idle runners whose environment changed are stopped and
    /// replaced; busy runners finish their job on the image they booted.
    public func update(environments: [RunnerEnvironment]) {
        configuration.environments = environments
        for entry in live.values where !entry.committed && entry.state != .stopping {
            let now = environments.first { $0.name == entry.environment.name }
            guard now != entry.environment else { continue }
            log("\(entry.runner.name): its environment changed, replacing it")
            stop(entry)
        }
        publish()
    }

    /// Holds `bytes` of the memory budget for an image build if it fits next to running jobs.
    /// A macOS build also needs a macOS VM slot; an idle macOS runner gives up its own.
    /// Idle runners that then no longer fit are stopped. False: try again later, or call
    /// ``releaseReservation()`` to give up.
    public func reserve(_ bytes: UInt64, os: RunnerOS = .linux) -> Bool {
        guard budget.fits(bytes, alreadyUsed: committedBytes) else { return false }
        if os == .macOS {
            // From here no runner takes a slot that comes free, so the next try finds it.
            buildWantsMacSlot = true
            guard MacVirtualMachineLimit.allows(.macOS, running: runningMacs) else {
                stopOneIdleMac()
                return false
            }
        }
        reservedBytes += bytes
        drainIdleThatNoLongerFit()
        publish()
        return true
    }

    public func releaseReservation() {
        reservedBytes = 0
        buildWantsMacSlot = false
        publish()
    }

    /// Adds, replaces or (with nil) clears a warning shown in the status.
    public func setWarning(_ key: String, _ text: String?) {
        warnings[key] = text
        publish()
    }

    /// Stops taking new jobs: idle runners are stopped, busy ones finish their job, then ``run()``
    /// returns. Cancelling the task that runs the pool instead stops busy runners too.
    /// Also before the pool serves (it is still reconciling): then it never starts serving, and
    /// whoever awaits ``run()`` is not left waiting for a pool that ignored the request.
    public func drain() {
        guard !draining else { return }
        draining = true
        guard serving else { return }
        log("draining: no new jobs; running jobs finish")
        stopIdle()
        writeStoppedHeartbeat()
        publish()
    }

    /// Pauses (with a reason) or resumes taking new jobs, for power and heat (``ServingPolicy``).
    /// Pausing stops idle runners, lets busy ones finish, and tells workflows the Mac is away: the
    /// routing variable goes back to its fallback and the heartbeat says stopped. Resuming starts
    /// runners again; the variable and heartbeat follow once one listens, as at the start.
    public func setPaused(_ reason: String?) async {
        guard reason != pausedReason else { return }
        let was = pausedReason
        pausedReason = reason
        if let reason {
            if was == nil {
                log("paused: \(reason)")
                if serving { stopIdle() }
                await announceAway()
            }
        } else {
            log("resumed: taking jobs again")
        }
        publish()
    }

    /// Workflows should stop sending jobs here: the routing variable back to its fallback, the
    /// heartbeat stopped. The next listening runner announces serving again.
    private func announceAway() async {
        guard announced else { return }
        announced = false
        if let task = heartbeatTask {
            heartbeatTask = nil
            task.cancel()
            await task.value
            await writeStoppedHeartbeat(force: true).value
        }
        if variableSet, let variable = configuration.fallbackVariable {
            variableSet = false
            let registry = registry, targets = configuration.scope.targets, log = log
            await Task.detached {
                for target in targets {
                    do { try await registry.setVariable(at: target, name: variable.name, value: variable.fallbackValue) } catch {
                        log("could not set \(variable.name) at \(target): \(error)")
                    }
                }
            }.value
        }
    }

    private func stopIdle() {
        for entry in live.values where entry.state == .starting || entry.state == .waiting {
            stop(entry)
        }
    }

    /// Stops an idle or starting runner's VM. Its supervisor removes the runner.
    private func stop(_ entry: LiveRunner) {
        live[entry.runner.name]?.state = .stopping
        live[entry.runner.name]?.stopRequested = true
        if let machine = entry.machine { Task { await machine.stop() } }
    }

    private func stopOneIdleMac() {
        let macs = live.values.filter { $0.environment.os == .macOS }
        // One that is already stopping will free its slot.
        guard !macs.contains(where: { $0.state == .stopping }),
              let idle = macs.filter({ !$0.committed && $0.machine != nil }).max(by: { $0.startedAt < $1.startedAt }) else { return }
        log("\(idle.runner.name): idle, making room for a macOS image build")
        stop(idle)
        publish()
    }

    /// Reconciles, then serves until the surrounding task is cancelled or ``drain()`` finishes. Then stops every VM,
    /// removes the runners and restores the fallback variable. Never throws.
    public func run() async {
        let report = await Reconciler(registry: registry, host: host, machineID: machineID,
                                      scope: configuration.scope,
                                      fallbackVariable: configuration.fallbackVariable).run()
        if !report.removedRunners.isEmpty { log("reconcile: removed \(report.removedRunners.count) orphaned runner(s)") }
        if report.removedLeftovers > 0 { log("reconcile: removed \(report.removedLeftovers) leftover VM(s)") }
        report.problems.forEach { log("reconcile: \($0)") }
        if !report.foreignRunners.isEmpty {
            setWarning("foreign", "Other Homerun runners are registered here (\(report.foreignRunners.joined(separator: ", "))): another Mac or macOS user serves the same place.")
        }

        guard !configuration.environments.isEmpty else {
            problem = "No environment is set up."
            publish()
            return
        }
        if draining { publish(); return }
        serving = true
        publish()

        await withTaskGroup(of: Void.self) { group in
            if configuration.scope.isOrganization {
                group.addTask { await self.keepAllWarm() }
            } else {
                group.addTask { await self.pollQueuedJobs() }
            }
        }

        serving = false
        // Cancelled: stop every VM. Draining: busy runners finish their job. Either way, wait
        // until each runner is removed.
        if draining && !Task.isCancelled { stopIdle() } else { supervisors.values.forEach { $0.cancel() } }
        while !live.isEmpty { await waitForChange(ignoringCancellation: true) }
        if let task = heartbeatTask {
            task.cancel()
            await task.value
            heartbeatTask = nil
            await writeStoppedHeartbeat().value
        }
        if variableSet, let variable = configuration.fallbackVariable {
            let targets = configuration.scope.targets
            let registry = registry
            // Detached: a cancelled task's network calls fail at once and the variable would stay.
            await Task.detached {
                for target in targets {
                    try? await registry.setVariable(at: target, name: variable.name, value: variable.fallbackValue)
                }
            }.value
        }
        publish()
    }

    // MARK: Warm runners (organisations)

    /// One ``keepWarm(_:)`` per environment, also for environments added while serving.
    private func keepAllWarm() async {
        await withTaskGroup(of: Void.self) { group in
            var started: Set<String> = []
            while !Task.isCancelled && !draining {
                for environment in configuration.environments where !started.contains(environment.name) {
                    started.insert(environment.name)
                    let name = environment.name
                    group.addTask { await self.keepWarm(name) }
                }
                await waitForChange()
            }
        }
    }

    private func keepWarm(_ name: String) async {
        guard case let .organization(org, _) = configuration.scope else { return }
        var failures = 0
        var backedOffStarts = 0
        while !Task.isCancelled && !draining {
            if failedStarts[name] == nil { backedOffStarts = 0 }
            // One idle runner per environment, and only while a busy one would still fit. An
            // environment whose first image is still building waits for it.
            while !Task.isCancelled && !draining {
                guard let environment = configuration.environments.first(where: { $0.name == name }) else { return }
                if pausedReason == nil && environment.hasImage && !hasIdle(environment) && fits(environment) { break }
                await waitForChange()
            }
            if Task.isCancelled || draining { return }
            // The last VM ended before its runner was ready. Starting the next one at once would
            // register and remove runners in a tight loop.
            if let count = failedStarts[name], count > backedOffStarts {
                backedOffStarts = count
                await backOff(after: count, HomerunError.host("The last \(name) VM stopped before its runner was ready; `homerun logs` with its name says why"))
                continue
            }
            // Read again at launch: the image may have changed while waiting.
            guard let environment = configuration.environments.first(where: { $0.name == name }) else { return }
            do {
                try await launch(environment, at: .organization(org), committed: false, warm: true)
                failures = 0
                if failedStarts[name] == nil { clearProblem() }
            } catch {
                guard !Task.isCancelled else { return }
                failures += 1
                await backOff(after: failures, error)
            }
        }
    }

    // MARK: On demand (picked repositories)

    private func pollQueuedJobs() async {
        var failures = 0
        while !Task.isCancelled && !draining {
            do {
                var stillQueued: Set<Int> = []
                for target in configuration.scope.targets {
                    let jobs = try await registry.queuedJobs(at: target)
                    stillQueued.formUnion(jobs.map(\.id))
                    for job in jobs { try await dispatch(job) }
                }
                // Forget jobs that are no longer queued, and jobs whose runner is gone (it took
                // another job), so those are tried again while they are still queued.
                dispatchedJobs = dispatchedJobs.filter { stillQueued.contains($0.key) && live[$0.value] != nil }
                failures = 0
                clearProblem()
                // Picked repositories start a runner only for a queued job, and a workflow that
                // routes by the variable or heartbeat would never queue one here while they say
                // "away". A working poll is what serving means here, once an image is ready.
                if configuration.environments.contains(where: \.hasImage) {
                    await announceServing(linux: configuration.environments.contains { $0.hasImage && LabelPolicy.takesPlainJobs($0) })
                }
                // With pushed events a poll only catches what an event missed.
                try await sleep(.seconds(eventsConnected ? max(configuration.pollSeconds, Self.pollSecondsWithEvents)
                                                         : configuration.pollSeconds))
            } catch {
                guard !Task.isCancelled else { return }
                failures += 1
                await backOff(after: failures, error)
            }
        }
    }

    /// How often picked repositories are polled while job events arrive from a Homerun service.
    public static let pollSecondsWithEvents = 300

    /// Starts a runner for a queued job of a picked repository, unless one was started for it, no
    /// environment's runner would match it, or it does not fit the budget (the next poll or event
    /// tries again).
    private func dispatch(_ job: QueuedJob) async throws {
        guard !draining, pausedReason == nil, !dispatchedJobs.keys.contains(job.id), !dispatching.contains(job.id) else { return }
        guard configuration.scope.targets.contains(job.target) else { return }
        guard let environment = LabelPolicy.environment(
            for: job, in: configuration.environments.filter(\.hasImage), extra: configuration.extraLabels) else { return }
        guard fits(environment) else { return }
        dispatching.insert(job.id)
        defer { dispatching.remove(job.id) }
        log("job \(job.id) queued at \(job.target): starting a \(environment.name) runner")
        dispatchedJobs[job.id] = try await launch(environment, at: job.target, committed: true, warm: false)
    }

    // MARK: Job events (Homerun service)

    /// A `workflow_job` event pushed by the Homerun service. Picked repositories start a runner for
    /// a queued job at once instead of at the next poll. Organisations keep a warm runner, which
    /// GitHub hands the job itself.
    public func jobEvent(_ job: QueuedJob, action: String) async {
        guard serving, action == "queued", !configuration.scope.isOrganization else { return }
        do { try await dispatch(job) } catch {
            log("job \(job.id): \(error); the next poll tries again")
        }
    }

    /// Whether job events are connected; polling slows down while they are.
    public func setEventsConnected(_ connected: Bool) {
        eventsConnected = connected
    }

    /// The Homerun service's watchdog set the routing variable to its fallback while this Mac was
    /// silent. If the pool had announced serving, it does so again at those targets.
    public func takeBackVariable(at targets: [String]) async {
        guard variableSet, let variable = configuration.fallbackVariable else { return }
        let wanted = Set(targets.map { $0.lowercased() })
        for target in configuration.scope.targets where wanted.contains(target.description.lowercased()) {
            do {
                try await registry.setVariable(at: target, name: variable.name, value: variable.servingValue)
                log("\(variable.name) at \(target) points at this Mac again (the watchdog had switched it while it was away)")
            } catch {
                log("could not set \(variable.name) at \(target): \(error)")
            }
        }
    }

    // MARK: One runner, one VM, one job

    /// Registers a runner and starts its VM. Returns the runner's name once the VM runs; a
    /// supervisor task then waits for it to exit and removes the runner.
    @discardableResult
    private func launch(_ environment: RunnerEnvironment, at target: RunnerTarget,
                        committed: Bool, warm: Bool) async throws -> String {
        // Taken before the first suspension, so two launches cannot both see the last macOS slot.
        var holdsMacSlot = environment.os == .macOS
        if holdsMacSlot { launchingMacs += 1 }
        defer { if holdsMacSlot { launchingMacs -= 1 } }
        if let free = freeDiskBytes?(), let refusal = DiskGate.refusalForJob(freeBytes: free) {
            throw HomerunError.refused(refusal)
        }
        try await checkGate(target)
        // Before registering: a runner registered for a VM that cannot start would look idle on
        // GitHub and be offered jobs it can never run.
        try await host.prepare(environment)
        let labels = LabelPolicy.labels(for: environment, extra: configuration.extraLabels)
        try LabelPolicy.validate(labels, os: environment.os, arch: environment.arch)
        let name = RunnerName.make(machineID: machineID)
        let runner = try await registry.registerJITRunner(
            at: target, name: name, labels: labels, runnerGroupID: configuration.scope.runnerGroupID,
            allowPublicRepository: hasPublicOverride(target))
        live[name] = LiveRunner(runner: runner, environment: environment, machine: nil, state: .starting,
                                committed: committed, warm: warm, startedAt: Date())
        if holdsMacSlot { launchingMacs -= 1; holdsMacSlot = false }   // `live` counts it now
        publish()

        let machine: any RunningMachine
        do {
            machine = try await host.start(name: name, environment: environment,
                                           jitConfig: runner.encodedConfiguration) { [weak self] event in
                Task { await self?.handle(event, runner: name) }
            }
        } catch {
            live[name] = nil
            let registry = registry
            await Task.detached { try? await registry.remove(at: target, runnerID: runner.id) }.value
            publish()
            throw error
        }
        live[name]?.machine = machine
        log("\(name): VM started (\(environment.name), \(target))")
        supervisors[name] = Task { await self.supervise(name, runner: runner, machine: machine, warm: warm) }
        publish()
        return name
    }

    private func supervise(_ name: String, runner: JITRunner, machine: any RunningMachine, warm: Bool) async {
        let target = runner.target

        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await machine.waitUntilExit() }
                if warm { group.addTask { await self.recycleWhenIdle(name) } }
                // The first to finish ends the other: an exit ends the timer, a recycle stops the
                // machine, which ends the wait.
                await group.next()
                group.cancelAll()
            }
        } onCancel: {
            Task { await machine.stop() }
        }

        if warm, let entry = live[name], !entry.listened, !entry.stopRequested, !Task.isCancelled {
            failedStarts[entry.environment.name, default: 0] += 1
        }
        live[name]?.state = .stopping
        publish()
        // Detached: when the agent stops, this task is cancelled, and a cancelled task's network
        // calls fail at once, which would leave runners registered.
        let registry = registry
        await Task.detached {
            await machine.stop()
            try? await registry.remove(at: target, runnerID: runner.id)
        }.value
        live[name] = nil
        supervisors[name] = nil
        log("\(name): finished")
        publish()
    }

    private func handle(_ event: MachineEvent, runner name: String) async {
        guard live[name] != nil else { return }
        switch event {
        case .listening:
            live[name]?.listened = true
            if live[name]?.state == .starting { live[name]?.state = .waiting }
            if let environment = live[name]?.environment {
                if failedStarts.removeValue(forKey: environment.name) != nil { clearProblem() }
                await announceServing(linux: LabelPolicy.takesPlainJobs(environment))
            }
        case let .jobStarted(job):
            live[name]?.listened = true
            live[name]?.state = .busy
            live[name]?.committed = true
            live[name]?.job = job.isEmpty ? nil : job
            live[name]?.jobStartedAt = Date()
            log("\(name): running job \(job)")
            drainIdleThatNoLongerFit()
        case let .jobDetails(details):
            live[name]?.details = details
            let job = live[name]?.job.map { "job \($0) of " } ?? ""
            log("\(name): \(job)\(details.summary)\(details.runURL.map { " (\($0.absoluteString))" } ?? "")")
        case let .jobFinished(result):
            guard let entry = live[name] else { break }
            let job = entry.job ?? "job"
            log("\(name): \(job)\(entry.details.map { " of \($0.summary)" } ?? "") finished, \(result)")
            recentJobs.insert(FinishedJob(runner: name, environment: entry.environment.name, job: job,
                                          details: entry.details, result: result,
                                          startedAt: entry.jobStartedAt, finishedAt: Date()), at: 0)
            recentJobs = Array(recentJobs.prefix(RunnerPoolStatus.recentJobLimit))
        }
        publish()
    }

    /// Stops idle runners, newest first, while busy runners plus them exceed the budget.
    private func drainIdleThatNoLongerFit() {
        let idle = live.values.filter { !$0.committed && $0.state != .stopping }
            .sorted { $0.startedAt > $1.startedAt }
        var used = committedBytes
        for runner in idle.reversed() {   // oldest first keeps its place
            if budget.fits(runner.environment.memoryBytes, alreadyUsed: used) {
                used += runner.environment.memoryBytes
            } else if runner.machine != nil {
                log("\(runner.runner.name): idle and no longer fits the memory budget, draining")
                stop(runner)
            }
        }
    }

    private func recycleWhenIdle(_ name: String) async {
        while !Task.isCancelled {
            do { try await sleep(.seconds(configuration.idleRecycleSeconds)) } catch { return }
            guard let entry = live[name], entry.state == .waiting else { continue }
            // Ask GitHub too; if it cannot be asked, assume busy: killing a job is the worse mistake.
            let busy = (try? await registry.runner(at: entry.runner.target, id: entry.runner.id))
                .map { $0?.busy ?? false } ?? true
            if !busy, live[name]?.state == .waiting {
                log("\(name): idle for \(configuration.idleRecycleSeconds) s, replacing")
                live[name]?.stopRequested = true
                await entry.machine?.stop()
                return
            }
        }
    }

    // MARK: Gates, budget, variable

    /// The person allowed this public repository with a typed confirmation.
    private func hasPublicOverride(_ target: RunnerTarget) -> Bool {
        guard case let .repository(owner, name) = target else { return false }
        return configuration.publicRepositoryOverrides.contains { $0.lowercased() == "\(owner)/\(name)".lowercased() }
    }

    private func checkGate(_ target: RunnerTarget) async throws {
        let decision: SafetyGate.Decision
        switch (target, configuration.scope) {
        case let (.organization(org), .organization(_, groupID)):
            decision = SafetyGate.decide(group: try await registry.runnerGroup(organization: org, id: groupID))
        case let (.repository(owner, name), _):
            decision = SafetyGate.decide(repository: try await registry.repository(owner: owner, name: name),
                                         override: hasPublicOverride(target))
        default:
            throw HomerunError.invalidConfiguration("\(target) does not match the scope")
        }
        switch decision {
        case .allow: warnings["gate:\(target)"] = nil
        case let .warn(text): warnings["gate:\(target)"] = text
        case let .refuse(text): throw HomerunError.refused(text)
        }
    }

    private var committedBytes: UInt64 {
        live.values.filter(\.committed).reduce(reservedBytes) { $0 + $1.environment.memoryBytes }
    }

    /// The memory budget has room, and for a macOS VM a slot is free.
    private func fits(_ environment: RunnerEnvironment) -> Bool {
        budget.fits(environment.memoryBytes, alreadyUsed: committedBytes)
            && MacVirtualMachineLimit.allows(environment.os, running: runningMacs + (buildWantsMacSlot ? 1 : 0))
    }

    /// macOS VMs of runners: idle, busy, still starting or not gone yet.
    private var runningMacs: Int {
        launchingMacs + live.values.filter { $0.environment.os == .macOS }.count
    }

    private func hasIdle(_ environment: RunnerEnvironment) -> Bool {
        live.values.contains { $0.warm && !$0.committed && $0.state != .stopping && $0.environment.name == environment.name }
    }

    /// The variable flips to the serving value once a runner is actually listening, not when the
    /// agent starts, so it never points at a Mac that cannot take the job. The heartbeat starts
    /// then too. The variable sends jobs to `homerun`, which only Linux runners carry, so a macOS
    /// runner starts just the heartbeat.
    private func announceServing(linux: Bool) async {
        guard !draining, pausedReason == nil else { return }
        if !announced {
            announced = true
            startHeartbeat()
        }
        guard linux, !variableSet, let variable = configuration.fallbackVariable else { return }
        variableSet = true
        for target in configuration.scope.targets {
            do { try await registry.setVariable(at: target, name: variable.name, value: variable.servingValue) } catch {
                log("could not set \(variable.name) at \(target): \(error)")
            }
        }
    }

    // MARK: Heartbeat (token path, M3.7)

    /// The operating systems served right now, for the heartbeat. Empty while draining. X64 does
    /// not count as Linux: the route action sends jobs to `homerun`, which X64 runners lack.
    private var servedSystems: [RunnerOS] {
        guard serving, !draining, pausedReason == nil else { return [] }
        return configuration.environments.filter { $0.hasImage && ($0.os == .macOS || LabelPolicy.takesPlainJobs($0)) }.map(\.os)
    }

    private func startHeartbeat() {
        guard heartbeatTask == nil, let variable = configuration.heartbeatVariable else { return }
        let writer = HeartbeatWriter(
            variable: variable,
            serving: { [weak self] in await self?.servedSystems ?? [] },
            write: { [registry, targets = configuration.scope.targets] heartbeat in
                for target in targets {
                    try await registry.setVariable(at: target, name: variable.name, value: heartbeat.encoded)
                }
            },
            sleep: sleep, log: log)
        heartbeatTask = Task { await writer.run() }
    }

    /// Says at once that this Mac stopped, so workflows do not wait for the heartbeat to go stale.
    /// Detached: a cancelled task's network calls fail at once.
    @discardableResult
    private func writeStoppedHeartbeat(force: Bool = false) -> Task<Void, Never> {
        guard announced || force, let variable = configuration.heartbeatVariable else { return Task {} }
        let registry = registry, targets = configuration.scope.targets, log = log
        let value = Heartbeat.stopped(at: Date()).encoded
        return Task.detached {
            for target in targets {
                do { try await registry.setVariable(at: target, name: variable.name, value: value) } catch {
                    log("could not write \(variable.name) at \(target): \(error)")
                }
            }
        }
    }

    private func backOff(after failures: Int, _ error: any Error) async {
        problem = "\(error)"
        publish()
        // 5 s doubling to 5 min: a bad token or a refused gate is not retried in a tight loop, and
        // recovers without anyone restarting the agent.
        let delay = min(300, 5 * (1 << min(failures - 1, 6)))
        log("\(error); retrying in \(delay) s")
        try? await sleep(.seconds(delay))
    }

    private func clearProblem() {
        guard problem != nil else { return }
        problem = nil
        publish()
    }

    private func publish() {
        onStatus(status)
        let waiters = changeWaiters
        changeWaiters = []
        waiters.forEach { $0.resume() }
    }

    /// Suspends until the next change. Cancellation wakes it, unless told to ignore it.
    private func waitForChange(ignoringCancellation: Bool = false) async {
        if ignoringCancellation {
            await withCheckedContinuation { changeWaiters.append($0) }
            return
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume() } else { changeWaiters.append(continuation) }
            }
        } onCancel: {
            Task { await self.wakeAll() }
        }
    }

    private func wakeAll() {
        let waiters = changeWaiters
        changeWaiters = []
        waiters.forEach { $0.resume() }
    }
}
