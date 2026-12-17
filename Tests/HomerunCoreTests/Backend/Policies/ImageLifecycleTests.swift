import Foundation
import Testing
@testable import HomerunCore

@Suite struct ImageLifecycleTests {
    func built(_ name: String, runner: String, pinned: String? = nil, recipe: Bool = true) -> RunnerEnvironment {
        let r = EnvironmentRecipe(swiftVersions: ["6.2.4"], runnerVersion: pinned)
        var environment = RunnerEnvironment(name: name, rootfs: "/i/\(name).ext4", recipe: recipe ? r : nil)
        environment.built = BuiltImage(recipe: r, runnerVersion: runner, builtAt: Date(), allocatedBytes: 0)
        return environment
    }

    @Test func onlyEnvironmentsFollowingTheLatestRunnerAreRebuilt() {
        let environments = [built("old", runner: "2.339.1"), built("same", runner: "2.340.0"),
                            built("pinned", runner: "2.300.0", pinned: "2.300.0"), built("outside", runner: "2.1.0", recipe: false),
                            RunnerEnvironment(name: "unbuilt", rootfs: "", recipe: EnvironmentRecipe())]
        #expect(RunnerUpdate.outdated(environments, latest: "2.340.0") == ["old"])
        #expect(RunnerUpdate.outdated(environments, latest: "garbage").isEmpty)
        #expect(RunnerUpdate.outdated(environments, latest: "2.400.0") == ["old", "same"])
    }

    @Test func theJobDiskGate() {
        #expect(DiskGate.refusalForJob(freeBytes: 10 * gib) == nil)
        let refusal = DiskGate.refusalForJob(freeBytes: 9 * gib)
        #expect(refusal?.contains("9 GB") == true && refusal?.contains("10 GB") == true)
    }

    @Test func swiftUpdatesArePatchesOfTheSameMinor() {
        let releases = ["6.3", "6.2.4", "6.2.3", "6.1.2", "6.1"].map { SwiftRelease(version: $0) }
        #expect(SwiftRelease.updates(installed: ["6.2.3", "6.1.2", "6.3"], releases: releases) == ["6.2.3": "6.2.4"])
        #expect(SwiftRelease.updates(installed: ["6.1"], releases: releases) == ["6.1": "6.1.2"])
        // Both installed already: nothing to offer.
        #expect(SwiftRelease.updates(installed: ["6.2.3", "6.2.4"], releases: releases).isEmpty)
    }
}
