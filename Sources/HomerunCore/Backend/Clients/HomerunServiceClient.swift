import Foundation

/// ``RunnerRegistry`` through a Homerun service (NVMNovem/homerun-service): Novem's shared one by
/// default, or the owner's own. The Mac holds only a session from GitHub's device flow
/// (``ServiceDeviceFlow``); the service holds the GitHub App's key, checks that the signed-in user
/// administers the org or repository, and returns one-job configs, never an installation token.
///
/// The contract is `Docs/API.md` in NVMNovem/homerun-service; `Docs/ServiceAPI.md` here points to it.
public struct HomerunServiceClient: RunnerRegistry {
    private let baseURL: URL
    private let session: @Sendable () async throws -> Redacted<String>
    private let transport: any HTTPTransport

    public init(baseURL: URL, session: @escaping @Sendable () async throws -> Redacted<String>,
                transport: any HTTPTransport = URLSessionTransport()) {
        self.baseURL = baseURL
        self.session = session
        self.transport = transport
    }

    struct TargetBody: Codable, Equatable {
        var owner: String
        var repository: String?
        init(_ target: RunnerTarget) {
            switch target {
            case let .organization(org): owner = org; repository = nil
            case let .repository(o, r): owner = o; repository = r
            }
        }
        var query: String { "owner=\(owner)" + (repository.map { "&repository=\($0)" } ?? "") }
    }

    public func registerJITRunner(at target: RunnerTarget, name: String, labels: [String],
                                  runnerGroupID: Int, allowPublicRepository: Bool) async throws -> JITRunner {
        struct Body: Encodable {
            let target: TargetBody; let name: String; let labels: [String]; let runner_group_id: Int
            /// Sent only when true, so a request never says more than the person decided.
            let allow_public_repository: Bool?
        }
        struct Reply: Decodable { let runner_id: Int; let encoded_jit_config: String }
        let reply: Reply = try await call("POST", "/v1/runners/jitconfig",
                                          body: Body(target: TargetBody(target), name: name, labels: labels,
                                                     runner_group_id: runnerGroupID,
                                                     allow_public_repository: allowPublicRepository ? true : nil),
                                          expect: [201])
        return JITRunner(id: reply.runner_id, name: name, target: target,
                         encodedConfiguration: Redacted(reply.encoded_jit_config))
    }

    public func runner(at target: RunnerTarget, id: Int) async throws -> RegisteredRunner? {
        let response = try await raw("GET", "/v1/runners/\(id)?\(TargetBody(target).query)")
        if response.status == 404 { return nil }
        return try decode(response, expect: [200])
    }

    public func runners(at target: RunnerTarget) async throws -> [RegisteredRunner] {
        struct Reply: Decodable { let runners: [RegisteredRunner] }
        let reply: Reply = try await call("GET", "/v1/runners?\(TargetBody(target).query)", expect: [200])
        return reply.runners
    }

    public func remove(at target: RunnerTarget, runnerID: Int) async throws {
        try check(try await raw("DELETE", "/v1/runners/\(runnerID)?\(TargetBody(target).query)"), expect: [204, 404])
    }

    public func setVariable(at target: RunnerTarget, name: String, value: String) async throws {
        struct Body: Encodable { let target: TargetBody; let value: String }
        try check(try await raw("PUT", "/v1/variables/\(name)", body: Body(target: TargetBody(target), value: value)),
                  expect: [204])
    }

    public func repository(owner: String, name: String) async throws -> RepositoryFacts {
        struct Reply: Decodable { let full_name: String; let visibility: String; let fork_pull_request_workflows: Bool? }
        let reply: Reply = try await call("GET", "/v1/repositories/\(owner)/\(name)", expect: [200])
        guard let visibility = RepositoryFacts.Visibility(rawValue: reply.visibility) else {
            throw HomerunError.malformedResponse("visibility \(reply.visibility)")
        }
        return RepositoryFacts(fullName: reply.full_name, visibility: visibility,
                               forkPullRequestWorkflows: reply.fork_pull_request_workflows)
    }

    public func runnerGroup(organization: String, id: Int) async throws -> RunnerGroupFacts {
        struct Reply: Decodable { let id: Int; let name: String; let allows_public_repositories: Bool }
        let reply: Reply = try await call("GET", "/v1/orgs/\(organization)/runner-groups/\(id)", expect: [200])
        return RunnerGroupFacts(id: reply.id, name: reply.name, allowsPublicRepositories: reply.allows_public_repositories)
    }

    // MARK: Setup pickers

    public func accounts() async throws -> [AccountChoice] {
        struct Reply: Decodable { struct Account: Decodable { let login: String; let type: String }; let accounts: [Account] }
        let reply: Reply = try await call("GET", "/v1/accounts", expect: [200])
        return reply.accounts.map { AccountChoice(login: $0.login, isOrganization: $0.type == "Organization") }
    }

    public func runnerGroups(organization: String) async throws -> [RunnerGroupFacts] {
        try Self.checkLogin(organization)
        struct Reply: Decodable {
            struct Group: Decodable { let id: Int; let name: String; let allows_public_repositories: Bool }
            let runner_groups: [Group]
        }
        let reply: Reply = try await call("GET", "/v1/orgs/\(organization)/runner-groups", expect: [200])
        return reply.runner_groups.map { RunnerGroupFacts(id: $0.id, name: $0.name, allowsPublicRepositories: $0.allows_public_repositories) }
    }

    public func repositories(owner: String) async throws -> [RepositoryChoice] {
        try Self.checkLogin(owner)
        struct Reply: Decodable {
            struct Repo: Decodable { let full_name: String; let `private`: Bool; let default_branch: String? }
            let repositories: [Repo]
        }
        let reply: Reply = try await call("GET", "/v1/accounts/\(owner)/repositories", expect: [200])
        return reply.repositories.map { RepositoryChoice(fullName: $0.full_name, isPrivate: $0.private, defaultBranch: $0.default_branch) }
    }

    /// A login goes into a path: letters, digits and dashes only.
    static func checkLogin(_ login: String) throws {
        guard !login.isEmpty, login.count <= 39,
              login.unicodeScalars.allSatisfy({ ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "-" }) else {
            throw HomerunError.refused("\(login) is not a GitHub account name.")
        }
    }

    /// Until the service pushes `workflow_job` events over its WebSocket (M3.6), it answers the
    /// same question from its webhook inbox.
    public func queuedJobs(at target: RunnerTarget) async throws -> [QueuedJob] {
        guard case .repository = target else { return [] }
        struct Reply: Decodable {
            struct Job: Decodable { let id: Int; let run_id: Int; let labels: [String] }
            let jobs: [Job]
        }
        let reply: Reply = try await call("GET", "/v1/queued-jobs?\(TargetBody(target).query)", expect: [200])
        return reply.jobs.map { QueuedJob(id: $0.id, runID: $0.run_id, labels: $0.labels, target: target) }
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
        if response.status == 401 { throw HomerunError.refused("The Homerun service refused this Mac's sign-in. Sign in again with `homerun sign-in`.") }
        if response.status == 403 { throw HomerunError.refused("The Homerun service says you are not an admin there: \(GitHubClient.excerpt(response.body))") }
        if response.status == 409 { throw HomerunError.refused("GitHub refused the change: \(GitHubClient.excerpt(response.body))") }
        if response.status == 429 || response.status == 503 {
            throw HomerunError.refused("The Homerun service is busy or not set up (\(response.status)); retrying later.")
        }
        throw HomerunError.unexpectedStatus(response.status, GitHubClient.excerpt(response.body))
    }

    private func raw(_ method: String, _ path: String, body: (any Encodable)? = nil) async throws -> HTTPResponse {
        guard let url = URL(string: baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else {
            throw HomerunError.malformedResponse(path)
        }
        var headers = ["Authorization": "Bearer \(try await session().value)", "Accept": "application/json",
                       "User-Agent": GitHubClient.userAgent]
        var data: Data?
        if let body {
            data = try JSONEncoder().encode(body)
            headers["Content-Type"] = "application/json"
        }
        return try await transport.send(HTTPRequest(method: method, url: url, headers: headers, body: data))
    }
}
