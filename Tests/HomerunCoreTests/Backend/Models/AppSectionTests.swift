import Foundation
import Testing
@testable import HomerunCore

@Suite struct AppSectionTests {
    @Test func theSidebarIsInPlanOrder() {
        #expect(AppSection.allCases.map(\.title) == ["Overview", "Jobs", "Environments", "GitHub", "Settings"])
    }

    @Test func onlyJobsCarriesABadge() {
        let busy = RunnerSnapshot(name: "r", environment: "default", target: "o", state: .busy, memoryBytes: 1, startedAt: Date())
        let status = RunnerPoolStatus(serving: true, runners: [busy, busy])
        #expect(AppSection.jobs.badge(status) == 2)
        #expect(AppSection.overview.badge(status) == 0)
        #expect(AppSection.jobs.badge(nil) == 0)
    }

    @Test func openingFromTheMenuBarGoesWhereTheActionIs() {
        #expect(AppSection.destination(for: StatusSummary(tone: .working, title: "", symbolName: "")) == .jobs)
        #expect(AppSection.destination(for: StatusSummary(tone: .attention, title: "", symbolName: "")) == .overview)
    }
}
