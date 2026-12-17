import Foundation

/// What one runner is doing, for the CLI and (later) the app.
public enum RunnerState: String, Sendable, Equatable, Codable {
    /// Registering and starting its VM.
    case starting
    /// The runner is listening and waiting for GitHub to hand it a job.
    case waiting
    /// A job is running (seen from the runner's own "Running job" output).
    case busy
    /// Stopping its VM and removing it from GitHub.
    case stopping
}

public struct RunnerSnapshot: Sendable, Equatable, Codable {
    public var name: String
    public var environment: String
    public var target: String
    public var state: RunnerState
    public var memoryBytes: UInt64
    public var startedAt: Date
    /// The running job's name, as the runner prints it ("Running job: build"); nil until a job starts.
    public var job: String?
    /// Repository, workflow and branch of the running job, a few seconds after it starts.
    public var details: JobDetails?
    /// When the job started; `startedAt` is when the VM started.
    public var jobStartedAt: Date?

    public init(name: String, environment: String, target: String, state: RunnerState,
                memoryBytes: UInt64, startedAt: Date, job: String? = nil, details: JobDetails? = nil,
                jobStartedAt: Date? = nil) {
        self.name = name
        self.environment = environment
        self.target = target
        self.state = state
        self.memoryBytes = memoryBytes
        self.startedAt = startedAt
        self.job = job
        self.details = details
        self.jobStartedAt = jobStartedAt
    }
}

/// A snapshot of the whole pool, delivered every time it changes and returned by `homerun status`.
public struct RunnerPoolStatus: Sendable, Equatable, Codable {
    public var serving: Bool
    public var runners: [RunnerSnapshot]
    public var budgetBytes: UInt64
    public var usedBytes: UInt64
    /// The latest reason serving is degraded, for a person. Nil when all is well.
    public var problem: String?
    /// Why the pool takes no new jobs for now (battery, sleep, heat); running jobs finish. Nil: it
    /// takes jobs.
    public var paused: String?
    /// Warnings that do not stop serving (token expiring, fork PRs allowed, foreign runners).
    public var warnings: [String]
    /// Image builds since the agent started, the running one with its live steps.
    public var builds: [ImageBuild]
    /// 0...1 while the Linux kernel downloads (the first run), else nil.
    public var kernelProgress: Double?
    /// Jobs this Mac finished since it started serving, newest first (at most `recentJobLimit`).
    public var recentJobs: [FinishedJob]
    /// Bytes on disk of each environment's build cache that exists.
    public var caches: [String: UInt64]

    public static let recentJobLimit = 20

    public init(serving: Bool = false, runners: [RunnerSnapshot] = [], budgetBytes: UInt64 = 0,
                usedBytes: UInt64 = 0, problem: String? = nil, warnings: [String] = [],
                builds: [ImageBuild] = [], kernelProgress: Double? = nil, recentJobs: [FinishedJob] = [],
                caches: [String: UInt64] = [:], paused: String? = nil) {
        self.paused = paused
        self.serving = serving
        self.runners = runners
        self.budgetBytes = budgetBytes
        self.usedBytes = usedBytes
        self.problem = problem
        self.warnings = warnings
        self.builds = builds
        self.kernelProgress = kernelProgress
        self.recentJobs = recentJobs
        self.caches = caches
    }

    private enum CodingKeys: String, CodingKey {
        case serving, runners, budgetBytes, usedBytes, problem, warnings, builds, kernelProgress, recentJobs, caches, paused
    }

    /// Lenient about fields an older agent does not send yet, so the app can still show it.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serving = try c.decode(Bool.self, forKey: .serving)
        runners = try c.decode([RunnerSnapshot].self, forKey: .runners)
        budgetBytes = try c.decode(UInt64.self, forKey: .budgetBytes)
        usedBytes = try c.decode(UInt64.self, forKey: .usedBytes)
        problem = try c.decodeIfPresent(String.self, forKey: .problem)
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
        builds = try c.decodeIfPresent([ImageBuild].self, forKey: .builds) ?? []
        kernelProgress = try c.decodeIfPresent(Double.self, forKey: .kernelProgress)
        recentJobs = try c.decodeIfPresent([FinishedJob].self, forKey: .recentJobs) ?? []
        caches = try c.decodeIfPresent([String: UInt64].self, forKey: .caches) ?? [:]
        paused = try c.decodeIfPresent(String.self, forKey: .paused)
    }

    /// The build of `environment` that is queued or running, if any.
    public func activeBuild(_ environment: String) -> ImageBuild? {
        builds.first { $0.environment == environment && !$0.phase.isFinished }
    }

    public var busyCount: Int { runners.filter { $0.state == .busy }.count }
}
