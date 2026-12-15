import Foundation
import Testing
@testable import HomerunCore

@Suite struct EnvironmentRecipeTests {
    @Test func versionsCompareNumerically() {
        #expect(SwiftVersion(string: "6.10")! > SwiftVersion(string: "6.2.4")!)
        #expect(SwiftVersion(string: "6.2") == SwiftVersion(string: "6.2"))
        #expect(SwiftVersion(string: "6") == nil)
        #expect(SwiftVersion(string: "6.2.x") == nil)
        #expect(SwiftVersion(string: "6..2") == nil)
    }

    @Test func theDefaultIsChosenOrTheNewest() {
        #expect(EnvironmentRecipe(swiftVersions: ["6.2.4", "6.10.1", "6.3"]).effectiveDefaultSwift == "6.10.1")
        #expect(EnvironmentRecipe(swiftVersions: ["6.2.4", "6.3"], defaultSwift: "6.2.4").effectiveDefaultSwift == "6.2.4")
        #expect(EnvironmentRecipe().effectiveDefaultSwift == nil)
    }

    @Test func problemsAreNamed() {
        #expect(EnvironmentRecipe(swiftVersions: ["6.2.4"]).problem == nil)
        #expect(EnvironmentRecipe(swiftVersions: ["5.10"]).problem != nil)
        #expect(EnvironmentRecipe(swiftVersions: ["latest"]).problem != nil)
        #expect(EnvironmentRecipe(swiftVersions: ["6.2.4", "6.2.4"]).problem != nil)
        #expect(EnvironmentRecipe(swiftVersions: ["6.2.4"], defaultSwift: "6.3").problem != nil)
        #expect(EnvironmentRecipe(aptPackages: ["libssl-dev", "g++"]).problem == nil)
        // Anything that could change the generated script is refused.
        #expect(EnvironmentRecipe(aptPackages: ["git; rm -rf /"]).problem != nil)
        #expect(EnvironmentRecipe(aptPackages: ["$(id)"]).problem != nil)
        #expect(EnvironmentRecipe(aptPackages: ["-y"]).problem != nil)
        #expect(EnvironmentRecipe(runnerVersion: "v2").problem != nil)
    }

    @Test func changesSayWhatABuildDoes() {
        let old = EnvironmentRecipe(swiftVersions: ["6.2.4"], aptPackages: ["jq"])
        let new = EnvironmentRecipe(swiftVersions: ["6.2.4", "6.3"], aptPackages: ["libssl-dev"], script: "echo hi")
        #expect(new.changes(from: old) == [
            "Adds Swift 6.3", "Default Swift 6.2.4 → 6.3", "Adds packages: libssl-dev", "Removes packages: jq",
            "Changes your script",
        ])
        #expect(new.changes(from: nil) == ["Builds a new image."])
        #expect(new.changes(from: new).isEmpty)
    }

    @Test func anEnvironmentNeedsABuildUntilItsImageMatchesItsRecipe() {
        let recipe = EnvironmentRecipe(swiftVersions: ["6.2.4"])
        var e = RunnerEnvironment(name: "default", rootfs: "", recipe: recipe)
        #expect(e.needsBuild)
        e.rootfs = "/images/default-1.ext4"
        e.built = BuiltImage(recipe: recipe, runnerVersion: "2.338.2", builtAt: Date(), allocatedBytes: 1)
        #expect(!e.needsBuild)
        e.recipe?.swiftVersions.append("6.3")
        #expect(e.needsBuild)
        #expect(!RunnerEnvironment(name: "x", rootfs: "/a.ext4").needsBuild)
    }

    @Test func oldConfigurationsStillDecode() throws {
        let json = #"{"name":"default","os":"linux","arch":"arm64","rootfs":"/a.ext4","cpus":4,"memoryBytes":8589934592,"isDefault":true}"#
        let e = try JSONDecoder().decode(RunnerEnvironment.self, from: Data(json.utf8))
        #expect(e.recipe == nil && e.built == nil && e.previousRootfs == nil)
    }

    @Test func environmentNamesAreLabelSafe() {
        #expect(ConfigurationFile.isEnvironmentName("default"))
        #expect(ConfigurationFile.isEnvironmentName("swift-6-3"))
        #expect(!ConfigurationFile.isEnvironmentName("Default"))
        #expect(!ConfigurationFile.isEnvironmentName("-x"))
        #expect(!ConfigurationFile.isEnvironmentName("a/b"))
        #expect(!ConfigurationFile.isEnvironmentName(""))
    }
}
