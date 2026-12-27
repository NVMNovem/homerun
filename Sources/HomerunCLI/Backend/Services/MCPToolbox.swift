import Foundation
import HomerunCore

/// Runs the ``MCPTool``s against the agent. Answers are JSON or a sentence; a thrown error is
/// shown to the model as the tool's failure.
actor MCPToolbox {
    private let env: CLIEnvironment
    /// How long a tool waits for a change that must wait for running jobs before it answers.
    private let patience: Duration
    /// A pause that still waits for running jobs. Starting again before it ends does nothing.
    private var pausing = false

    init(_ env: CLIEnvironment, patience: Duration = .seconds(5)) {
        self.env = env
        self.patience = patience
    }

    struct ToolError: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    func call(_ tool: MCPTool, arguments: JSONValue) async throws -> String {
        guard case let .object(fields) = arguments else { throw ToolError("The arguments must be an object.") }
        if let unknown = fields.keys.sorted().first(where: { !tool.arguments.contains($0) }) {
            throw ToolError("\(tool.rawValue) has no argument \(unknown).")
        }
        switch tool {
        case .status: return try await status()
        case .doctor: return try await doctor()
        case .listRunners: return try Self.json(await agentStatus().runners)
        case .listJobs: return try Self.json(await agentStatus().recentJobs)
        case .jobLog: return try await log(fields)
        case .listEnvironments: return try await environments()
        case .checkWorkflow: return try await checkWorkflow(fields)
        case .buildEnvironment: return try await build(fields)
        case .pause: return try await pause()
        case .resume: return try await resume()
        case .setScope: return try await setScope(fields)
        }
    }

    // MARK: Read

    private struct StatusAnswer: Encodable {
        var serving: Bool
        var paused: String?
        var problem: String?
        var warnings: [String]
        var serves: String?
        var runners: Int
        var busy: Int
        var memoryBudgetGB: Double
        var memoryUsedGB: Double
        var routingVariable: String?
        var heartbeatVariable: String?
        var builds: [ImageBuild]
        var hint: String?
    }

    private func status() async throws -> String {
        let status = try await agentStatus()
        let configuration = try await env.connection.configuration()
        let serves: String? = switch configuration?.scope {
        case let .organization(name, group)?: "organisation \(name), runner group \(group)"
        case let .repositories(list)?: "repositories \(list.joined(separator: ", "))"
        case nil: nil
        }
        return try Self.json(StatusAnswer(
            serving: status.serving, paused: status.paused, problem: status.problem, warnings: status.warnings, serves: serves,
            runners: status.runners.count, busy: status.busyCount,
            memoryBudgetGB: Self.gigabytes(status.budgetBytes), memoryUsedGB: Self.gigabytes(status.usedBytes),
            routingVariable: configuration?.fallbackVariable?.name, heartbeatVariable: configuration?.heartbeatVariable?.name,
            builds: status.builds.filter { !$0.phase.isFinished },
            hint: configuration == nil ? "Nothing is set up yet. The person opens the Homerun app, or runs `homerun setup`." : nil))
    }

    private func doctor() async throws -> String {
        var facts: SystemFacts
        do { facts = try await env.connection.systemFacts() } catch {
            facts = env.localFacts()
            facts.agentReachable = false
        }
        return try Self.json(HomerunCore.Doctor.check(facts, client: env.client))
    }

    private func log(_ fields: [String: JSONValue]) async throws -> String {
        let runner = try Self.string("runner", in: fields)
        var lines = 100
        if let value = fields["lines"] {
            guard case let .int(n) = value, (1...MCPTool.maximumLogLines).contains(n) else {
                throw ToolError("lines must be a whole number from 1 to \(MCPTool.maximumLogLines).")
            }
            lines = n
        }
        return try await env.connection.logs(runner: runner, lines: lines)
    }

    private struct EnvironmentAnswer: Encodable {
        var name: String
        var isDefault: Bool
        var labels: [String]
        var os: String
        var arch: String
        var cpus: Int
        var memoryGB: Double
        var recipe: EnvironmentRecipe?
        var hasImage: Bool
        /// The recipe changed since the image was built.
        var needsBuild: Bool
        var builtAt: Date?
        var runnerVersion: String?
        var lastBuild: ImageBuild?
    }

    private func environments() async throws -> String {
        let configuration = try await configuration()
        let builds = try await agentStatus().builds
        return try Self.json(configuration.environments.map { e in
            EnvironmentAnswer(
                name: e.name, isDefault: e.isDefault, labels: LabelPolicy.labels(for: e, extra: configuration.extraLabels),
                os: e.os.label, arch: e.arch.label, cpus: e.cpus, memoryGB: Self.gigabytes(e.memoryBytes),
                recipe: e.recipe, hasImage: e.hasImage, needsBuild: e.needsBuild, builtAt: e.built?.builtAt,
                runnerVersion: e.built?.runnerVersion, lastBuild: builds.first { $0.environment == e.name })
        })
    }

    private func checkWorkflow(_ fields: [String: JSONValue]) async throws -> String {
        guard let content = try Self.string("content", in: fields) else { throw ToolError("content is missing: pass the workflow file's text.") }
        let repository = try Self.string("repository", in: fields)
        if let repository, RunnerTarget(repository: repository) == nil { throw ToolError("\(repository) is not OWNER/NAME.") }
        let context = await env.workflowContext(repository: repository)
        var answer: [String: JSONValue] = ["problems": try JSONValue(encoding: WorkflowCheck.problems(in: content, context: context))]
        if context.runnerLabels == nil { answer["notChecked"] = "labels and routing: nothing is set up on this Mac, or the agent does not answer" }
        if repository != nil, context.repositoryIsPublic == nil { answer["visibility"] = "unknown: this Mac's GitHub access does not list the repository" }
        return JSONValue.object(answer).text(pretty: true)
    }

    // MARK: Change

    private func build(_ fields: [String: JSONValue]) async throws -> String {
        guard let name = try Self.string("environment", in: fields) else { throw ToolError("environment is missing.") }
        try await env.connection.buildImage(environment: name)
        return "Building the \(name) image in the background. Follow it with list_environments, or job_log with runner \(ImageBuild.logName(name))."
    }

    private func pause() async throws -> String {
        let busy = try await agentStatus().busyCount
        if pausing { return "Already stopping: \(busy) job(s) still run. No new jobs are taken." }
        pausing = true
        let connection = env.connection
        let finished = try await finishes {
            // The agent finishes the pause even when this server quits.
            do { try await connection.stop(drain: true) } catch { await self.pauseEnded(); throw error }
            await self.pauseEnded()
        }
        return finished ? "Stopped. No jobs run and none are taken until resume."
            : "Stopping: no new jobs are taken, and \(busy) running job(s) finish first."
    }

    private func pauseEnded() { pausing = false }

    private func resume() async throws -> String {
        if pausing { throw ToolError("The pause still waits for running jobs to finish. Resume when list_runners is empty.") }
        try await env.connection.start()
        return "Started. status shows when it serves, or why not."
    }

    private func setScope(_ fields: [String: JSONValue]) async throws -> String {
        let add = try Self.repositories("add", in: fields), remove = try Self.repositories("remove", in: fields)
        guard !add.isEmpty || !remove.isEmpty else { throw ToolError("Give repositories to add or remove.") }
        var configuration = try await configuration()
        guard case var .repositories(list) = configuration.scope else {
            throw ToolError("This Mac serves an organisation through a runner group. Which repositories may use it is set on that runner group, on GitHub.")
        }
        func isIn(_ list: [String], _ name: String) -> Bool { list.contains { $0.lowercased() == name.lowercased() } }
        if let missing = remove.first(where: { !isIn(list, $0) }) { throw ToolError("\(missing) is not served by this Mac.") }
        let new = add.filter { !isIn(list, $0) }
        for repository in new {
            // Unknown counts as public: only a repository GitHub says is private goes in.
            guard await env.isPublic(repository) == false else {
                throw ToolError("\(repository) cannot be added: it is public, or this Mac's GitHub access does not list it as private. \(SafetyGate.publicRepositoryText)")
            }
        }
        list = list.filter { !isIn(remove, $0) } + new
        guard !list.isEmpty else { throw ToolError("That removes the last repository. Use pause to stop taking jobs.") }
        // A repository that goes loses its override too, or it could come back as a public one.
        configuration.publicRepositoryOverrides.removeAll { isIn(remove, $0) }
        configuration.scope = .repositories(list)
        if let problem = ConfigurationFile.problem(in: configuration) { throw ToolError("Not changed: \(problem).") }
        let connection = env.connection, changed = configuration
        let finished = try await finishes { try await connection.setConfiguration(changed) }
        return "This Mac now serves \(list.joined(separator: ", "))." + (finished ? "" : " It applies once running jobs finish.")
    }

    // MARK: Helpers

    /// Runs `change` and waits a moment for it. False: it goes on in the background, because it
    /// waits for running jobs, which can take longer than a client waits for a tool.
    private func finishes(_ change: @escaping @Sendable () async throws -> Void) async throws -> Bool {
        let patience = patience
        let (results, continuation) = AsyncStream.makeStream(of: Result<Bool, any Error>.self)
        Task {
            do { try await change(); continuation.yield(.success(true)) } catch { continuation.yield(.failure(error)) }
        }
        let timer = Task {
            try await Task.sleep(for: patience)
            continuation.yield(.success(false))
        }
        defer { timer.cancel() }
        for await result in results { return try result.get() }
        return false
    }

    private func agentStatus() async throws -> RunnerPoolStatus {
        do { return try await env.connection.status() } catch {
            throw ToolError("The Homerun agent is not reachable (\(error)). doctor says what is wrong.")
        }
    }

    private func configuration() async throws -> PoolConfiguration {
        guard let configuration = try await env.connection.configuration() else {
            throw ToolError("Nothing is set up yet. The person opens the Homerun app, or runs `homerun setup`.")
        }
        return configuration
    }

    /// Scrubbed string by string, so that a pattern cannot eat the JSON around a value.
    private static func json(_ value: some Encodable) throws -> String {
        try JSONValue(encoding: value).mapStrings(SecretScrubber.scrub).text(pretty: true)
    }

    private static func gigabytes(_ bytes: UInt64) -> Double { (Double(bytes) / Double(UInt64.gibibyte) * 10).rounded() / 10 }

    private static func string(_ name: String, in fields: [String: JSONValue]) throws -> String? {
        guard let value = fields[name], value != .null else { return nil }
        guard let text = value.string, !text.isEmpty else { throw ToolError("\(name) must be text.") }
        return text
    }

    private static func repositories(_ name: String, in fields: [String: JSONValue]) throws -> [String] {
        guard let value = fields[name], value != .null else { return [] }
        guard case let .array(items) = value else { throw ToolError("\(name) must be a list of OWNER/NAME.") }
        return try items.map { item in
            guard let text = item.string, RunnerTarget(repository: text) != nil else { throw ToolError("\(name) must be a list of OWNER/NAME.") }
            return text
        }
    }
}
