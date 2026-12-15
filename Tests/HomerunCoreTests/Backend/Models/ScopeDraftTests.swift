import Foundation
import Testing
@testable import HomerunCore

@Suite struct ScopeDraftTests {
    let budget = MemoryBudget(installedBytes: 16 * .gibibyte)

    @Test func anOrganisationNeedsANameAndAGroup() {
        #expect(ScopeDraft(organization: "", runnerGroup: "3").problem != nil)
        #expect(ScopeDraft(organization: "Funico", runnerGroup: "").problem != nil)
        #expect(ScopeDraft(organization: "Funico", runnerGroup: "x").problem != nil)
        #expect(ScopeDraft(organization: "Funico/x", runnerGroup: "3").problem != nil)
        let ok = ScopeDraft(organization: " Funico ", runnerGroup: "3")
        #expect(ok.problem == nil)
        #expect(ok.scope == .organization(name: "Funico", runnerGroupID: 3))
    }

    @Test func repositoriesAreSplitOnLinesCommasAndSpaces() {
        let draft = ScopeDraft(kind: .repositories, repositories: "vdk/app\nvdk/site, vdk/docs")
        #expect(draft.scope == .repositories(["vdk/app", "vdk/site", "vdk/docs"]))
        #expect(ScopeDraft(kind: .repositories, repositories: "app").problem == "app is not OWNER/NAME.")
        #expect(ScopeDraft(kind: .repositories).problem != nil)
    }

    @Test func aFirstSetupGetsADefaultEnvironmentHomerunBuilds() throws {
        let draft = ScopeDraft(organization: "Funico", runnerGroup: "3")
        let c = try #require(draft.configuration(existing: nil, budget: budget, swift: "6.2.4"))
        #expect(c.environments.count == 1)
        #expect(c.environments[0].name == "default")
        #expect(!c.environments[0].hasImage)
        #expect(c.environments[0].recipe == EnvironmentRecipe(swiftVersions: ["6.2.4"]))
        #expect(c.environments[0].memoryBytes == budget.defaultLinuxVM.memoryBytes)
        #expect(ConfigurationFile.problem(in: c) == nil)
    }

    @Test func changingKeepsTheRest() throws {
        let existing = PoolConfiguration(
            scope: .organization(name: "Funico", runnerGroupID: 3),
            environments: [RunnerEnvironment(name: "default", rootfs: "/old", cpus: 2, memoryBytes: 4 * .gibibyte),
                           RunnerEnvironment(name: "big", rootfs: "/big", isDefault: false)],
            extraLabels: ["fast"])
        var draft = ScopeDraft(existing)
        #expect(draft.organization == "Funico")
        #expect(draft.runnerGroup == "3")
        draft.kind = .repositories
        draft.repositories = "vdk/app"
        let c = try #require(draft.configuration(existing: existing, budget: budget, swift: "6.3"))
        #expect(c.scope == .repositories(["vdk/app"]))
        #expect(c.environments == existing.environments)
        #expect(c.extraLabels == ["fast"])
    }
}
