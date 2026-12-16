import Foundation
import Testing
@testable import HomerunCore

@Suite struct GitHubClientTests {
    static let token = "github_pat_TESTTOKEN"
    func client(_ transport: RecordingTransport, expiry: (@Sendable (Date) -> Void)? = nil) -> GitHubClient {
        GitHubClient(credential: { Redacted(Self.token) }, transport: transport, onTokenExpiry: expiry ?? { _ in })
    }

    @Test func listsForSetupWithTheToken() async throws {
        let transport = RecordingTransport { request in
            switch request.url.path {
            case "/user": json(200, #"{"login":"vdk"}"#)
            case "/orgs/NVMNovem/actions/runner-groups": json(200, #"{"total_count":1,"runner_groups":[{"id":2,"name":"homerun"}]}"#)
            default: json(200, #"[{"full_name":"vdk/app","private":true},{"full_name":"other/x","private":true}]"#)
            }
        }
        let c = client(transport)
        #expect(try await c.accounts() == [AccountChoice(login: "vdk", isOrganization: false)])
        // A group whose public setting is not reported counts as allowing public repositories.
        #expect(try await c.runnerGroups(organization: "NVMNovem").first?.allowsPublicRepositories == true)
        #expect(try await c.repositories(owner: "vdk") == [RepositoryChoice(fullName: "vdk/app", isPrivate: true)])
    }

    @Test(arguments: [
        (RunnerTarget.organization("NVMNovem"), 7, "/orgs/NVMNovem/actions/runners/generate-jitconfig"),
        (RunnerTarget.repository(owner: "vdk", name: "app"), 1, "/repos/vdk/app/actions/runners/generate-jitconfig"),
    ])
    func registersPerScope(target: RunnerTarget, group: Int, path: String) async throws {
        let transport = RecordingTransport { _ in json(201, #"{"runner":{"id":42,"name":"x"},"encoded_jit_config":"SECRETJIT"}"#) }
        let runner = try await client(transport).registerJITRunner(
            at: target, name: "homerun-abc-1", labels: ["self-hosted", "Linux"], runnerGroupID: group,
            allowPublicRepository: false)
        #expect(runner.id == 42)
        #expect(runner.encodedConfiguration.value == "SECRETJIT")
        #expect("\(runner)".contains("SECRETJIT") == false)
        let request = try #require(transport.requests.first)
        #expect(request.method == "POST")
        #expect(request.path == path)
        #expect(request.headers["Authorization"] == "Bearer \(Self.token)")
        #expect(request.headers["X-GitHub-Api-Version"] == "2022-11-28")
        let body = request.bodyJSON
        #expect(body["name"] as? String == "homerun-abc-1")
        #expect(body["runner_group_id"] as? Int == group)
        #expect(body["labels"] as? [String] == ["self-hosted", "Linux"])
        #expect(!request.bodyText.contains(Self.token))
    }

    @Test func errorsNeverContainTheToken() async {
        let transport = RecordingTransport { _ in json(500, "boom \(String(repeating: "x", count: 500))") }
        do {
            _ = try await client(transport).runners(at: .organization("o"))
            Issue.record("expected an error")
        } catch {
            #expect("\(error)".contains("500"))
            #expect(!"\(error)".contains(Self.token))
            #expect("\(error)".count < 300)
        }
    }

    @Test func badCredentialsAndMissingPermissionsAreNamed() async {
        let bad = RecordingTransport { _ in json(401, #"{"message":"Bad credentials"}"#) }
        await #expect(throws: HomerunError.badCredentials) { try await client(bad).runners(at: .organization("o")) }
        let forbidden = RecordingTransport { _ in
            json(403, #"{"message":"Resource not accessible"}"#,
                 headers: ["X-Accepted-GitHub-Permissions": "organization_self_hosted_runners=read"])
        }
        await #expect(throws: HomerunError.missingPermission("organization_self_hosted_runners=read")) {
            try await client(forbidden).runners(at: .organization("o"))
        }
    }

    @Test func reportsTheTokenExpiryFromEveryResponse() async throws {
        final class Box: @unchecked Sendable { var dates: [Date] = [] }
        let box = Box()
        let transport = RecordingTransport { _ in
            json(200, #"{"total_count":0,"runners":[]}"#, headers: ["github-authentication-token-expiration": "2027-01-02 20:06:15 UTC"])
        }
        _ = try await client(transport, expiry: { box.dates.append($0) }).runners(at: .organization("o"))
        #expect(box.dates.map(\.timeIntervalSince1970) == [1_798_920_375])
    }

    @Test func aMissingRunnerIsNilAndRemovingOneIsFine() async throws {
        let transport = RecordingTransport { _ in json(404, "") }
        let c = client(transport)
        #expect(try await c.runner(at: .organization("o"), id: 1) == nil)
        try await c.remove(at: .repository(owner: "o", name: "r"), runnerID: 1)
        #expect(transport.requests.last?.path == "/repos/o/r/actions/runners/1")
        #expect(transport.requests.last?.method == "DELETE")
    }

    @Test func settingAMissingVariableCreatesIt() async throws {
        let transport = RecordingTransport { $0.method == "PATCH" ? json(404, "") : json(201, "") }
        try await client(transport).setVariable(at: .organization("o"), name: "HOMERUN_RUNNER", value: "homerun")
        #expect(transport.requests.map(\.method) == ["PATCH", "POST"])
        #expect(transport.requests[1].path == "/orgs/o/actions/variables")
        #expect(transport.requests[1].bodyJSON["visibility"] as? String == "private")
    }

    @Test func readsRepositoryVisibilityAndForkSetting() async throws {
        let transport = RecordingTransport { request in
            request.path.hasSuffix("fork-pr-workflows-private-repos")
                ? json(200, #"{"run_workflows_from_fork_pull_requests":true}"#)
                : json(200, #"{"full_name":"o/r","private":true,"visibility":"private"}"#)
        }
        let facts = try await client(transport).repository(owner: "o", name: "r")
        #expect(facts == RepositoryFacts(fullName: "o/r", visibility: .private, forkPullRequestWorkflows: true))
    }

    @Test func aPublicRepositoryIsPublicEvenWithoutAVisibilityField() async throws {
        let transport = RecordingTransport { _ in json(200, #"{"full_name":"o/r","private":false}"#) }
        let facts = try await client(transport).repository(owner: "o", name: "r")
        #expect(facts.visibility == .public)
        #expect(transport.requests.count == 1)   // no fork check for public repositories
    }

    @Test func readsTheRunnerGroup() async throws {
        let transport = RecordingTransport { _ in json(200, #"{"id":3,"name":"Homerun","allows_public_repositories":false,"visibility":"selected"}"#) }
        let group = try await client(transport).runnerGroup(organization: "o", id: 3)
        #expect(group == RunnerGroupFacts(id: 3, name: "Homerun", allowsPublicRepositories: false))
        #expect(transport.requests[0].path == "/orgs/o/actions/runner-groups/3")
    }

    @Test func queuedJobsAreQueuedRunsThenTheirQueuedJobs() async throws {
        let transport = RecordingTransport { request in
            if request.path.contains("/actions/runs?status=queued") {
                return json(200, #"{"total_count":1,"workflow_runs":[{"id":11}]}"#)
            }
            return json(200, #"{"jobs":[{"id":1,"run_id":11,"status":"queued","labels":["self-hosted","homerun"]},{"id":2,"run_id":11,"status":"in_progress","labels":[]}]}"#)
        }
        let target = RunnerTarget.repository(owner: "o", name: "r")
        let jobs = try await client(transport).queuedJobs(at: target)
        #expect(jobs == [QueuedJob(id: 1, runID: 11, labels: ["self-hosted", "homerun"], target: target)])
        #expect(transport.requests.map(\.path) == [
            "/repos/o/r/actions/runs?status=queued&per_page=50",
            "/repos/o/r/actions/runs/11/jobs?filter=latest&per_page=100",
        ])
        #expect(try await client(transport).queuedJobs(at: .organization("o")).isEmpty)
    }
}
