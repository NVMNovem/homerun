import Foundation
import Testing
@testable import HomerunCore

@Suite struct StatusSummaryTests {
    let org = PoolConfiguration(scope: .organization(name: "Funico", runnerGroupID: 3),
                                environments: [RunnerEnvironment(name: "default", rootfs: "/i.ext4")])
    let repos = PoolConfiguration(scope: .repositories(["vdk/app", "vdk/site"]),
                                  environments: [RunnerEnvironment(name: "default", rootfs: "/i.ext4")])

    func runner(_ state: RunnerState) -> RunnerSnapshot {
        RunnerSnapshot(name: "r", environment: "default", target: "Funico", state: state,
                       memoryBytes: 8 * .gibibyte, startedAt: Date())
    }

    @Test func anUnreachableAgentNeedsAttention() {
        let s = StatusSummary.make(status: nil, facts: nil, configuration: org)
        #expect(s.tone == .attention)
        #expect(s.title == "Agent not running")
    }

    @Test func nothingSetUpIsOff() {
        let s = StatusSummary.make(status: RunnerPoolStatus(), facts: SystemFacts(), configuration: nil)
        #expect(s.tone == .off)
        #expect(s.title == "Not set up")
    }

    @Test func noCredentialNeedsAttention() {
        let s = StatusSummary.make(status: RunnerPoolStatus(serving: true), facts: SystemFacts(credential: .none), configuration: org)
        #expect(s.tone == .attention)
        #expect(s.title == "Not signed in")
    }

    @Test func aProblemIsShownWithItsText() {
        let s = StatusSummary.make(status: RunnerPoolStatus(serving: false, problem: "runner group allows public repositories"),
                                   facts: SystemFacts(), configuration: org)
        #expect(s.tone == .attention)
        #expect(s.title == "Not serving")
        #expect(s.detail == "runner group allows public repositories")
    }

    @Test func stoppedIsPaused() {
        let s = StatusSummary.make(status: RunnerPoolStatus(serving: false), facts: SystemFacts(), configuration: org)
        #expect(s.tone == .off)
        #expect(s.title == "Paused")
    }

    @Test func busyRunnersAreCountedWithMemory() {
        let status = RunnerPoolStatus(serving: true, runners: [runner(.busy), runner(.busy), runner(.waiting)],
                                      budgetBytes: 48 * .gibibyte, usedBytes: 24 * .gibibyte)
        let s = StatusSummary.make(status: status, facts: SystemFacts(), configuration: org)
        #expect(s.tone == .working)
        #expect(s.title == "Running 2 jobs")
        #expect(s.detail == "24 GB of 48 GB in use")
        let one = StatusSummary.make(status: RunnerPoolStatus(serving: true, runners: [runner(.busy)]),
                                     facts: SystemFacts(), configuration: org)
        #expect(one.title == "Running 1 job")
    }

    @Test func idleSaysWhatItWaitsFor() {
        let status = RunnerPoolStatus(serving: true, runners: [runner(.waiting), runner(.starting)])
        #expect(StatusSummary.make(status: status, facts: SystemFacts(), configuration: org).detail == "1 runner ready for Funico")
        #expect(StatusSummary.make(status: RunnerPoolStatus(serving: true), facts: SystemFacts(), configuration: repos).detail
            == "Watching 2 repositories")
        #expect(StatusSummary.make(status: status, facts: SystemFacts(), configuration: org).tone == .idle)
    }

    @Test func aBuildShowsWhenNoJobRuns() {
        let building = ImageBuild(environment: "default", phase: .downloading, detail: "Swift 6.3")
        let s = StatusSummary.make(status: RunnerPoolStatus(serving: true, builds: [building]), facts: SystemFacts(), configuration: org)
        #expect(s.title == "Building the default image")
        #expect(s.detail == "Swift 6.3")
        let done = ImageBuild(environment: "default", phase: .succeeded)
        #expect(StatusSummary.make(status: RunnerPoolStatus(serving: true, builds: [done]), facts: SystemFacts(), configuration: org).tone == .idle)
    }

    @Test func gigabytesAreWholeOrOneDecimal() {
        #expect(gigabytes(8 * .gibibyte) == "8 GB")
        #expect(gigabytes(15 * .gibibyte / 2) == "7.5 GB")
    }
}
