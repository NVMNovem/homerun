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

@Suite struct X64EnvironmentTests {
    @Test func anX64EnvironmentGetsTheX64LabelsAndDownloads() {
        var draft = EnvironmentDraft(budget: MemoryBudget(installedBytes: 32 * gib), swift: "6.2.4")
        draft.name = "amd64"
        draft.arch = .x64
        #expect(draft.problem(existing: [], budget: MemoryBudget(installedBytes: 32 * gib)) == nil)
        let environment = draft.environment(existing: nil)
        #expect(environment.arch == .x64)
        #expect(LabelPolicy.labels(for: environment) == ["self-hosted", "Linux", "X64", "homerun-x64", "homerun-amd64"])

        let files = ProvisionScript.downloads(for: environment.recipe!, runnerVersion: "2.340.0", arch: .x64)
        #expect(files.map(\.url.absoluteString).contains(
            "https://github.com/actions/runner/releases/download/v2.340.0/actions-runner-linux-x64-2.340.0.tar.gz"))
        #expect(files.map(\.url.absoluteString).contains(
            "https://download.swift.org/swift-6.2.4-release/ubuntu2404/swift-6.2.4-RELEASE/swift-6.2.4-RELEASE-ubuntu24.04.tar.gz"))
        let script = ProvisionScript.render(environment.recipe!, runnerVersion: "2.340.0", arch: .x64)
        #expect(script.contains("actions-runner-linux-x64-2.340.0.tar.gz"))
        #expect(script.contains("swift-6.2.4-RELEASE-ubuntu24.04.tar.gz\""))
        #expect(!script.contains("aarch64"))
        // arm64 stays as it was.
        #expect(ProvisionScript.render(environment.recipe!, runnerVersion: "2.340.0").contains("ubuntu24.04-aarch64.tar.gz"))
    }

    @Test func x64IsNeverTheDefaultAndNeverChangesLater() {
        let budget = MemoryBudget(installedBytes: 32 * gib)
        var draft = EnvironmentDraft(budget: budget, swift: "6.2.4")
        draft.name = "intel"
        draft.arch = .x64
        draft.isDefault = true
        #expect(draft.problem(existing: [], budget: budget)?.contains("default") == true)
        let existing = RunnerEnvironment(name: "intel", rootfs: "/i.ext4", isDefault: false, recipe: EnvironmentRecipe(swiftVersions: ["6.2.4"]))
        var edit = EnvironmentDraft(existing)
        edit.arch = .x64
        #expect(edit.problem(existing: [existing], budget: budget)?.contains("cannot change") == true)
    }

    @Test func doctorAsksForRosettaOnlyWhenAnX64EnvironmentNeedsIt() {
        let missing = SystemFacts(rosettaInstalled: false, needsRosetta: true)
        #expect(Doctor.check(missing).first { $0.name == "Rosetta" }?.outcome == .failure)
        #expect(Doctor.check(SystemFacts(rosettaInstalled: false, needsRosetta: false)).allSatisfy { $0.name != "Rosetta" })
        #expect(Doctor.check(SystemFacts(rosettaInstalled: true, needsRosetta: true)).first { $0.name == "Rosetta" }?.outcome == .ok)
    }
}
