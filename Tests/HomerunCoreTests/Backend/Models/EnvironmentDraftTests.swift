import Foundation
import Testing
@testable import HomerunCore

@Suite struct EnvironmentDraftTests {
    let budget = MemoryBudget(installedBytes: 16 * .gibibyte)
    let base = PoolConfiguration(scope: .organization(name: "o", runnerGroupID: 3), environments: [
        RunnerEnvironment(name: "default", rootfs: "/i/default-1.ext4", recipe: EnvironmentRecipe(swiftVersions: ["6.2.4"])),
    ])

    @Test func aNewEnvironmentNeedsAFreeLabelSafeName() {
        var draft = EnvironmentDraft(budget: budget, swift: "6.3")
        #expect(draft.problem(existing: base.environments, budget: budget) != nil)
        draft.name = "Default"
        #expect(draft.problem(existing: base.environments, budget: budget) != nil)
        draft.name = "default"
        #expect(draft.problem(existing: base.environments, budget: budget) == "There is already an environment called default.")
        draft.name = "swift-63"
        #expect(draft.problem(existing: base.environments, budget: budget) == nil)
    }

    @Test func memoryMustFitTheBudget() {
        var draft = EnvironmentDraft(base.environments[0])
        draft.memoryGB = 12
        #expect(draft.problem(existing: base.environments, budget: budget)?.contains("does not fit") == true)
    }

    @Test func addingKeepsTheDefaultAndStartsWithoutAnImage() {
        var draft = EnvironmentDraft(budget: budget, swift: "6.3")
        draft.name = "next"
        draft.packages = "libssl-dev\njq"
        let c = draft.apply(to: base)
        #expect(c.environments.map(\.name) == ["default", "next"])
        #expect(!c.environments[1].isDefault)
        #expect(!c.environments[1].hasImage)
        #expect(c.environments[1].recipe?.aptPackages == ["libssl-dev", "jq"])
        #expect(ConfigurationFile.problem(in: c) == nil)
    }

    @Test func editingKeepsTheImageUntilTheNewOneIsBuilt() {
        var draft = EnvironmentDraft(base.environments[0])
        draft.swiftVersions.insert("6.3")
        draft.defaultSwift = "6.2.4"
        let c = draft.apply(to: base)
        #expect(c.environments[0].rootfs == "/i/default-1.ext4")
        #expect(c.environments[0].recipe?.swiftVersions == ["6.2.4", "6.3"])
        #expect(c.environments[0].recipe?.defaultSwift == "6.2.4")
        #expect(c.environments[0].needsBuild)
    }

    @Test func aBlankScriptIsNoScript() {
        var draft = EnvironmentDraft(base.environments[0])
        draft.script = "  \n"
        #expect(draft.recipe.script == "")
    }
}
