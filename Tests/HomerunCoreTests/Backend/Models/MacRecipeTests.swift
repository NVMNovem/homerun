import Foundation
import Testing
@testable import HomerunCore

@Suite struct MacRecipeTests {
    @Test func refusesWhatCannotBeBuilt() {
        #expect(MacRecipe().problem == nil)
        #expect(MacRecipe(xcode: "/x/Xcode_26.2.xip", simulators: ["iOS"], homebrewPackages: ["swiftlint", "node@22", "a/tap/b"], minimumMacOS: "27.1").problem == nil)
        #expect(MacRecipe(xcode: "/x/Xcode.app").problem != nil)
        #expect(MacRecipe(simulators: ["iOS"]).problem == "Simulators need Xcode.")
        #expect(MacRecipe(xcode: "/x.xip", simulators: ["iOS; rm"]).problem != nil)
        for bad in ["$(id)", "a b", "-x", "a;b", "colima", "homebrew/core/podman"] {
            #expect(MacRecipe(homebrewPackages: [bad]).problem != nil, "\(bad)")
        }
        #expect(MacRecipe(minimumMacOS: "26.1").problem?.contains("27 or later") == true)
        #expect(MacRecipe(minimumMacOS: "newest").problem != nil)
        #expect(MacRecipe(minimumMacOS: "27").problem == nil)
        #expect(EnvironmentRecipe(swiftVersions: ["6.3"], macOS: MacRecipe()).problem != nil)
        #expect(EnvironmentRecipe(aptPackages: ["jq"], macOS: MacRecipe()).problem != nil)
    }

    @Test func namesXcodeByItsVersion() {
        #expect(MacRecipe.xcodeName("/d/Xcode_26.2_Apple_silicon.xip") == "Xcode 26.2")
        #expect(MacRecipe.xcodeName("/d/Xcode_27_beta_3.xip") == "Xcode 27 beta 3")
        #expect(MacRecipe.xcodeName("/d/my$(id).xip") == "myid")
    }

    @Test func saysWhatChanges() {
        let old = EnvironmentRecipe(macOS: MacRecipe(xcode: "/x/Xcode_26.2.xip", homebrewPackages: ["jq"]))
        let new = EnvironmentRecipe(macOS: MacRecipe(xcode: "/x/Xcode_26.3.xip", simulators: ["iOS"]))
        #expect(new.changes(from: old) == ["Xcode 26.2 → Xcode 26.3", "Adds simulators: iOS", "Removes packages: jq"])
    }

    @Test func aLinuxRecipeFromBeforeStillDecodes() throws {
        let json = #"{"swiftVersions":["6.2.4"],"aptPackages":[],"script":"","baseImage":"u"}"#
        #expect(try JSONDecoder().decode(EnvironmentRecipe.self, from: Data(json.utf8)).macOS == nil)
    }

    @Test func theNewestBaseThatIsNewEnoughIsUsed() {
        let paths = ["/i/macos-27.0.1-26A1.macbase", "/i/macos-27.10-26K1.macbase", "/i/macos-27.9-26J1.macbase", "/i/default-1.ext4"]
        #expect(MacBaseImage.best(of: paths, minimum: nil)?.version == "27.10")
        #expect(MacBaseImage.best(of: paths, minimum: "27.10")?.build == "26K1")
        #expect(MacBaseImage.best(of: paths, minimum: "28") == nil)
        #expect(MacBaseImage.isVersion("27.0", atLeast: "27"))
    }

    @Test func readsInstallProgress() {
        #expect(MacInstallRequest.progress(in: "x\n" + MacInstallRequest.progressLine(0.25) + "\n" + MacInstallRequest.progressLine(0.5) + "\n") == 0.5)
        #expect(MacInstallRequest.progress(in: "installing") == nil)
    }

    @Test func aMacDraftBecomesAMacEnvironment() {
        let budget = MemoryBudget(installedBytes: 16 * .gibibyte)
        var draft = EnvironmentDraft(budget: budget, swift: "6.3")
        draft.name = "macos"
        #expect(draft.problem(existing: [], budget: budget) != nil)
        draft.os = .macOS
        draft.packages = "swiftlint"
        draft.simulators = ["iOS"]   // ignored without Xcode
        #expect(draft.problem(existing: [], budget: budget) == nil)
        let environment = draft.environment(existing: nil)
        #expect(environment.os == .macOS)
        #expect(environment.recipe == EnvironmentRecipe(macOS: MacRecipe(homebrewPackages: ["swiftlint"])))
        draft.xcode = "/x/Xcode_26.2.xip"
        #expect(EnvironmentDraft(draft.environment(existing: nil)).recipe.macOS?.simulators == ["iOS"])
        draft.arch = .x64
        #expect(draft.problem(existing: [], budget: budget) != nil)
    }
}
