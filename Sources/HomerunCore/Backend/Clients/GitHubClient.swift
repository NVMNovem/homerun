import Foundation

/// ``RunnerRegistry`` over GitHub's REST API with a fine-grained token held on the Mac: the token
/// path, which needs no server. Works for organisations (org runners in a runner group) and for
/// repositories (repo runners).
///
/// The token is asked for per request, so it can be rotated in the Keychain without a restart. It
/// only ever goes into the Authorization header; errors carry a short excerpt of the response,
/// never the request.
public struct GitHubClient: RunnerRegistry {
    public static let userAgent = "homerun"

    private let credential: @Sendable () async throws -> Redacted<String>
    private let transport: any HTTPTransport
    private let baseURL: URL
    private let onTokenExpiry: @Sendable (Date) -> Void

    /// - Parameter onTokenExpiry: Receives the expiry GitHub reports on every response
    ///   (`github-authentication-token-expiration`), so the agent can warn ahead of time.
    public init(credential: @escaping @Sendable () async throws -> Redacted<String>,
                transport: any HTTPTransport = URLSessionTransport(),
                baseURL: URL = URL(string: "https://api.github.com")!,
                onTokenExpiry: @escaping @Sendable (Date) -> Void = { _ in }) {
        self.credential = credential
        self.transport = transport
        self.baseURL = baseURL
        self.onTokenExpiry = onTokenExpiry
    }

    // MARK: Runners

    /// The token path has no second gate: `allowPublicRepository` was already decided by the pool.
    public func registerJITRunner(at target: RunnerTarget, name: String, labels: [String],
                                  runnerGroupID: Int, allowPublicRepository: Bool) async throws -> JITRunner {
        struct Body: Encodable {
            let name: String, runner_group_id: Int, labels: [String]
            let work_folder = "_work"
        }
        struct Reply: Decodable {
            struct Runner: Decodable { let id: Int }
            let runner: Runner
            let encoded_jit_config: String
        }
        let reply: Reply = try await call(
            "POST", "\(target.apiPrefix)/actions/runners/generate-jitconfig",
            body: Body(name: name, runner_group_id: runnerGroupID, labels: labels), expect: [201])
        return JITRunner(id: reply.runner.id, name: name, target: target,
                         encodedConfiguration: Redacted(reply.encoded_jit_config))
    }

    public func runner(at target: RunnerTarget, id: Int) async throws -> RegisteredRunner? {
        let response = try await raw("GET", "\(target.apiPrefix)/actions/runners/\(id)")
        if response.status == 404 { return nil }
        return try decode(response, expect: [200])
    }

    public func runners(at target: RunnerTarget) async throws -> [RegisteredRunner] {
        struct Reply: Decodable { let runners: [RegisteredRunner] }
        var all: [RegisteredRunner] = []
        for page in 1...20 {
            let reply: Reply = try await call(
                "GET", "\(target.apiPrefix)/actions/runners?per_page=100&page=\(page)", expect: [200])
            all += reply.runners
            if reply.runners.count < 100 { break }
        }
        return all
    }

    public func remove(at target: RunnerTarget, runnerID: Int) async throws {
        let response = try await raw("DELETE", "\(target.apiPrefix)/actions/runners/\(runnerID)")
        try check(response, expect: [204, 404])
    }

    // MARK: Variables

    public func setVariable(at target: RunnerTarget, name: String, value: String) async throws {
        // PATCH answers 404 for a variable that does not exist yet; then create it.
        let patch = try await raw("PATCH", "\(target.apiPrefix)/actions/variables/\(name)",
                                  body: ["name": name, "value": value])
        if patch.status == 204 { return }
        guard patch.status == 404 else { try check(patch, expect: [204]); return }
        var create = ["name": name, "value": value]
        if case .organization = target { create["visibility"] = "private" }
        let created = try await raw("POST", "\(target.apiPrefix)/actions/variables", body: create)
        try check(created, expect: [201])
    }

    // MARK: Safety gate facts

    public func repository(owner: String, name: String) async throws -> RepositoryFacts {
        struct Reply: Decodable { let full_name: String; let `private`: Bool; let visibility: String? }
        let reply: Reply = try await call("GET", "/repos/\(owner)/\(name)", expect: [200])
        let visibility: RepositoryFacts.Visibility =
            reply.visibility.flatMap(RepositoryFacts.Visibility.init(rawValue:)) ?? (reply.private ? .private : .public)
        // Only private repositories expose this, and only to some tokens: unknown is fine.
        struct Fork: Decodable { let run_workflows_from_fork_pull_requests: Bool }
        var fork: Bool?
        if visibility != .public,
           let r = try? await raw("GET", "/repos/\(owner)/\(name)/actions/permissions/fork-pr-workflows-private-repos"),
           r.status == 200 {
            fork = (try? JSONDecoder().decode(Fork.self, from: r.body))?.run_workflows_from_fork_pull_requests
        }
        return RepositoryFacts(fullName: reply.full_name, visibility: visibility, forkPullRequestWorkflows: fork)
    }

    public func runnerGroup(organization: String, id: Int) async throws -> RunnerGroupFacts {
        struct Reply: Decodable { let id: Int; let name: String; let allows_public_repositories: Bool }
        let reply: Reply = try await call("GET", "/orgs/\(organization)/actions/runner-groups/\(id)", expect: [200])
        return RunnerGroupFacts(id: reply.id, name: reply.name, allowsPublicRepositories: reply.allows_public_repositories)
    }

    // MARK: Setup pickers

    /// A fine-grained token belongs to one user and cannot list organisations: the token's user
    /// only. Setup lets the person type an organisation.
    public func accounts() async throws -> [AccountChoice] {
        struct User: Decodable { let login: String }
        let user: User = try await call("GET", "/user", expect: [200])
        return [AccountChoice(login: user.login, isOrganization: false)]
    }

    public func runnerGroups(organization: String) async throws -> [RunnerGroupFacts] {
        try HomerunServiceClient.checkLogin(organization)
        struct Reply: Decodable {
            struct Group: Decodable { let id: Int; let name: String; let allows_public_repositories: Bool? }
            let runner_groups: [Group]
        }
        let reply: Reply = try await call("GET", "/orgs/\(organization)/actions/runner-groups?per_page=100", expect: [200])
        // Unknown means allowed: the safe reading.
        return reply.runner_groups.map { RunnerGroupFacts(id: $0.id, name: $0.name, allowsPublicRepositories: $0.allows_public_repositories ?? true) }
    }

    /// The repositories of `owner` the token can see (its first 100).
    public func repositories(owner: String) async throws -> [RepositoryChoice] {
        try HomerunServiceClient.checkLogin(owner)
        struct Repo: Decodable { let full_name: String; let `private`: Bool; let default_branch: String? }
        let repos: [Repo] = try await call("GET", "/user/repos?per_page=100&sort=full_name", expect: [200])
        return repos.filter { $0.full_name.lowercased().hasPrefix(owner.lowercased() + "/") }
            .map { RepositoryChoice(fullName: $0.full_name, isPrivate: $0.private, defaultBranch: $0.default_branch) }
    }

    // MARK: Queued jobs

    /// GitHub has no "queued jobs" endpoint: list queued runs, then each run's jobs (1 + N calls).
    /// Organisations use warm runners instead, so they have nothing to poll.
    public func queuedJobs(at target: RunnerTarget) async throws -> [QueuedJob] {
        guard case .repository = target else { return [] }
        struct Runs: Decodable { struct Run: Decodable { let id: Int }; let workflow_runs: [Run] }
        struct Jobs: Decodable {
            struct Job: Decodable { let id: Int; let run_id: Int; let status: String; let labels: [String] }
            let jobs: [Job]
        }
        let runs: Runs = try await call("GET", "\(target.apiPrefix)/actions/runs?status=queued&per_page=50", expect: [200])
        var queued: [QueuedJob] = []
        for run in runs.workflow_runs {
            let jobs: Jobs = try await call("GET", "\(target.apiPrefix)/actions/runs/\(run.id)/jobs?filter=latest&per_page=100", expect: [200])
            queued += jobs.jobs.filter { $0.status == "queued" }
                .map { QueuedJob(id: $0.id, runID: $0.run_id, labels: $0.labels, target: target) }
        }
        return queued
    }

    // MARK: Plumbing

    private func call<Reply: Decodable>(_ method: String, _ path: String, body: (any Encodable)? = nil,
                                        expect: Set<Int>) async throws -> Reply {
        try decode(try await raw(method, path, body: body), expect: expect)
    }

    private func decode<Reply: Decodable>(_ response: HTTPResponse, expect: Set<Int>) throws -> Reply {
        try check(response, expect: expect)
        do { return try JSONDecoder().decode(Reply.self, from: response.body) } catch {
            throw HomerunError.malformedResponse("\(Reply.self)")
        }
    }

    private func check(_ response: HTTPResponse, expect: Set<Int>) throws {
        guard !expect.contains(response.status) else { return }
        switch response.status {
        case 401: throw HomerunError.badCredentials
        case 403 where response.headers["x-accepted-github-permissions"] != nil:
            throw HomerunError.missingPermission(response.headers["x-accepted-github-permissions"]!)
        default: throw HomerunError.unexpectedStatus(response.status, Self.excerpt(response.body))
        }
    }

    private func raw(_ method: String, _ path: String, body: (any Encodable)? = nil) async throws -> HTTPResponse {
        guard let url = URL(string: baseURL.absoluteString + path) else { throw HomerunError.malformedResponse(path) }
        var headers = [
            "Authorization": "Bearer \(try await credential().value)",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": Self.userAgent,
        ]
        var data: Data?
        if let body {
            data = try JSONEncoder().encode(body)
            headers["Content-Type"] = "application/json"
        }
        let response = try await transport.send(HTTPRequest(method: method, url: url, headers: headers, body: data))
        if let expiry = response.headers["github-authentication-token-expiration"].flatMap(TokenExpiry.parse) {
            onTokenExpiry(expiry)
        }
        return response
    }

    /// A short, single-line piece of a response for an error message.
    static func excerpt(_ data: Data) -> String {
        String(decoding: data.prefix(200), as: UTF8.self).replacingOccurrences(of: "\n", with: " ")
    }
}
