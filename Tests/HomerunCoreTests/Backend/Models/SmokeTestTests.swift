import Foundation
import Testing
@testable import HomerunCore

@Suite struct SmokeTestTests {
    @Test func theNewFilePageCarriesTheWorkflow() throws {
        let url = try #require(SmokeTest.newFileURL(repository: "vdk/app", branch: "main"))
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.host == "github.com" && components.path == "/vdk/app/new/main")
        #expect(components.queryItems?.first { $0.name == "filename" }?.value == ".github/workflows/homerun-smoke.yml")
        #expect(components.queryItems?.first { $0.name == "value" }?.value == SmokeTest.workflow)
        #expect(SmokeTest.newFileURL(repository: "nope", branch: "main") == nil)
    }

    @Test func theWorkflowAsksForHomerunAndRunsOnItsOwnPush() {
        #expect(SmokeTest.workflow.contains("runs-on: [self-hosted, homerun]"))
        #expect(SmokeTest.workflow.contains("name: Homerun smoke test"))
        #expect(SmokeTest.workflow.contains("paths: [.github/workflows/homerun-smoke.yml]"))
        #expect(SmokeTest.workflow.contains("workflow_dispatch:"))
    }

    @Test func progressFollowsTheSmokeJobOfThatRepository() {
        let since = Date(timeIntervalSince1970: 1_000)
        let smoke = JobDetails(repository: "vdk/app", workflow: SmokeTest.workflowName)
        let other = JobDetails(repository: "vdk/app", workflow: "CI")
        let running = RunnerSnapshot(name: "r", environment: "default", target: "vdk/app", state: .busy, memoryBytes: 1,
                                     startedAt: since, job: "smoke", details: smoke)
        #expect(SmokeTest.progress(in: nil, repository: "vdk/app", since: since) == .waiting)
        #expect(SmokeTest.progress(in: RunnerPoolStatus(runners: [running]), repository: "VDK/app", since: since) == .running(running))
        #expect(SmokeTest.progress(in: RunnerPoolStatus(runners: [running]), repository: "vdk/other", since: since) == .waiting)

        let old = FinishedJob(runner: "r0", environment: "default", job: "smoke", details: smoke, result: "Failed",
                              finishedAt: since.addingTimeInterval(-60))
        let ci = FinishedJob(runner: "r1", environment: "default", job: "build", details: other, result: "Succeeded",
                             finishedAt: since.addingTimeInterval(30))
        let done = FinishedJob(runner: "r2", environment: "default", job: "smoke", details: smoke, result: "Succeeded",
                               finishedAt: since.addingTimeInterval(60))
        #expect(SmokeTest.progress(in: RunnerPoolStatus(recentJobs: [ci, old]), repository: "vdk/app", since: since) == .waiting)
        #expect(SmokeTest.progress(in: RunnerPoolStatus(recentJobs: [done, ci, old]), repository: "vdk/app", since: since) == .finished(done))
    }
}
