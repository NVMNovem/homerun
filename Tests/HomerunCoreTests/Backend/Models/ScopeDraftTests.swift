import Foundation
import Testing
@testable import HomerunCore

@Suite struct ScopeDraftTests {
    let budget = MemoryBudget(installedBytes: 16 * .gibibyte)

    @Test func anOrganisationNeedsANameAGroupAndAnImage() {
        #expect(ScopeDraft(organization: "", runnerGroup: "3", imagePath: "/i").problem != nil)
        #expect(ScopeDraft(organization: "Funico", runnerGroup: "", imagePath: "/i").problem != nil)
        #expect(ScopeDraft(organization: "Funico", runnerGroup: "x", imagePath: "/i").problem != nil)
        #expect(ScopeDraft(organization: "Funico/x", runnerGroup: "3", imagePath: "/i").problem != nil)
        #expect(ScopeDraft(organization: "Funico", runnerGroup: "3").problem == "Choose the runner image.")
        let ok = ScopeDraft(organization: " Funico ", runnerGroup: "3", imagePath: "/i")
        #expect(ok.problem == nil)
        #expect(ok.scope == .organization(name: "Funico", runnerGroupID: 3))
    }

    @Test func repositoriesAreSplitOnLinesCommasAndSpaces() {
        let draft = ScopeDraft(kind: .repositories, repositories: "vdk/app\nvdk/site, vdk/docs", imagePath: "/i")
        #expect(draft.scope == .repositories(["vdk/app", "vdk/site", "vdk/docs"]))
        #expect(ScopeDraft(kind: .repositories, repositories: "app", imagePath: "/i").problem == "app is not OWNER/NAME.")
        #expect(ScopeDraft(kind: .repositories, imagePath: "/i").problem != nil)
    }

    @Test func aFirstSetupGetsADefaultEnvironmentSizedForThisMac() throws {
        let draft = ScopeDraft(organization: "Funico", runnerGroup: "3", imagePath: "/i.ext4")
        let c = try #require(draft.configuration(existing: nil, budget: budget))
        #expect(c.environments.count == 1)
        #expect(c.environments[0].name == "default")
        #expect(c.environments[0].rootfs == "/i.ext4")
        #expect(c.environments[0].memoryBytes == budget.defaultLinuxVM.memoryBytes)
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
        #expect(draft.imagePath == "/old")
        draft.kind = .repositories
        draft.repositories = "vdk/app"
        draft.imagePath = "/new"
        let c = try #require(draft.configuration(existing: existing, budget: budget))
        #expect(c.scope == .repositories(["vdk/app"]))
        #expect(c.environments[0].rootfs == "/new")
        #expect(c.environments[0].cpus == 2)
        #expect(c.environments[1].rootfs == "/big")
        #expect(c.extraLabels == ["fast"])
    }
}
