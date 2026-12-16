import Foundation
import Testing
@testable import HomerunCore

@Suite struct JobDetailsTests {
    @Test func parsesAPullRequestLine() throws {
        let d = try #require(JobDetails.parse(
            "homerun-job\tvdk/app\tCI\tfeature/x\t12\tabc1234\tpull_request\thttps://github.com/vdk/app/actions/runs/3/attempts/2"))
        #expect(d.repository == "vdk/app" && d.workflow == "CI" && d.pullRequest == 12 && d.event == "pull_request")
        #expect(d.source == "PR #12 (feature/x)")
        #expect(d.summary == "vdk/app · CI · PR #12 (feature/x)")
        #expect(d.runURL?.absoluteString == "https://github.com/vdk/app/actions/runs/3/attempts/2")
    }

    @Test func emptyFieldsAreNil() throws {
        let d = try #require(JobDetails.parse("homerun-job\tvdk/app\t\t\t\tabc1234\t\t"))
        #expect(d.workflow == nil && d.branch == nil && d.pullRequest == nil && d.runURL == nil)
        #expect(d.summary == "vdk/app · abc1234")
    }

    @Test func refusesOtherLinesAndNonHTTPSLinks() {
        #expect(JobDetails.parse("Running job: build") == nil)
        #expect(JobDetails.parse("homerun-job\t\tCI") == nil)
        #expect(JobDetails.parse("homerun-job\tvdk/app\tCI\tmain\t\tabc\tpush\tjavascript:alert(1)")?.runURL == nil)
        #expect(JobDetails.parse("homerun-job\tvdk/app\tCI\tmain\t\tabc\tpush\thttp://example.com")?.runURL == nil)
    }

    @Test func statusFromAnOlderAgentStillDecodes() throws {
        let json = #"{"serving":true,"runners":[],"budgetBytes":1,"usedBytes":0,"warnings":[],"builds":[]}"#
        let status = try JSONDecoder().decode(RunnerPoolStatus.self, from: Data(json.utf8))
        #expect(status.serving && status.recentJobs.isEmpty)
    }
}
