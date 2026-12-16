import Foundation

/// Which repository, workflow and branch a running job belongs to. The runner's own console only
/// prints the job's name, so the VM's job-started hook (`ProvisionScript.jobStartedHook`) prints
/// one tab-separated `homerun-job` line from the job's `GITHUB_*` variables:
///
///     homerun-job<TAB>repository<TAB>workflow<TAB>branch<TAB>pull request<TAB>commit<TAB>event<TAB>run URL
///
/// Display only: nothing here is a credential, and nothing decides what the runner may do.
public struct JobDetails: Sendable, Equatable, Codable {
    public var repository: String
    public var workflow: String?
    public var branch: String?
    public var pullRequest: Int?
    public var commit: String?
    public var event: String?
    /// The run on GitHub; https only.
    public var runURL: URL?

    public init(repository: String, workflow: String? = nil, branch: String? = nil, pullRequest: Int? = nil,
                commit: String? = nil, event: String? = nil, runURL: URL? = nil) {
        self.repository = repository
        self.workflow = workflow
        self.branch = branch
        self.pullRequest = pullRequest
        self.commit = commit
        self.event = event
        self.runURL = runURL
    }

    public static let marker = "homerun-job\t"

    /// Reads a `homerun-job` line; nil for any other line or one without a repository.
    public static func parse(_ line: String) -> JobDetails? {
        guard let start = line.range(of: marker) else { return nil }
        let fields = line[start.upperBound...].split(separator: "\t", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        func field(_ i: Int) -> String? { i < fields.count && !fields[i].isEmpty ? fields[i] : nil }
        guard let repository = field(0) else { return nil }
        let url = field(6).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil }
        return JobDetails(repository: repository, workflow: field(1), branch: field(2),
                          pullRequest: field(3).flatMap { Int($0) }, commit: field(4), event: field(5), runURL: url)
    }

    /// "main", "PR #12 (feature/x)" or "abc1234": where the code comes from, for one line.
    public var source: String? {
        if let pullRequest { return branch.map { "PR #\(pullRequest) (\($0))" } ?? "PR #\(pullRequest)" }
        return branch ?? commit
    }

    /// "Funico-NV/app · CI · main", for log lines and the CLI.
    public var summary: String {
        [repository, workflow, source].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A job this Mac ran since the agent started, newest first in `RunnerPoolStatus.recentJobs`.
public struct FinishedJob: Sendable, Equatable, Codable {
    public var runner: String
    public var environment: String
    /// The job's name, as the runner prints it.
    public var job: String
    public var details: JobDetails?
    /// "Succeeded", "Failed", "Canceled", as the runner prints it.
    public var result: String
    public var startedAt: Date?
    public var finishedAt: Date

    public init(runner: String, environment: String, job: String, details: JobDetails? = nil, result: String,
                startedAt: Date? = nil, finishedAt: Date) {
        self.runner = runner
        self.environment = environment
        self.job = job
        self.details = details
        self.result = result
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    public var succeeded: Bool { result.lowercased() == "succeeded" }
}
