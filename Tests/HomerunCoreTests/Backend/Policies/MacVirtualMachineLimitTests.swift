import Testing
@testable import HomerunCore

@Suite struct MacVirtualMachineLimitTests {
    @Test func twoMacVMsAndAnyNumberOfLinuxOnes() {
        #expect(MacVirtualMachineLimit.allows(.macOS, running: 1))
        #expect(!MacVirtualMachineLimit.allows(.macOS, running: 2))
        #expect(MacVirtualMachineLimit.allows(.linux, running: 2))
    }

    @Test func configurationsThatCannotBeServedAreRefused() {
        let org = RunnerScope.organization(name: "o", runnerGroupID: 3), repos = RunnerScope.repositories(["o/r"])
        func problem(_ scope: RunnerScope, _ envs: [RunnerEnvironment]) -> String? {
            ConfigurationFile.problem(in: PoolConfiguration(scope: scope, environments: envs))
        }
        let three = [environment(), macEnvironment("a"), macEnvironment("b"), macEnvironment("c")]
        #expect(problem(org, three)?.contains("at most 2 macOS environments") == true)
        // On demand no VM is kept idle, so any number of environments can take turns.
        #expect(problem(repos, three) == nil)
        #expect(problem(org, [environment(), macEnvironment()]) == nil)
        #expect(problem(org, [environment("macos")])?.contains("is for a macOS environment") == true)
        var mac = macEnvironment()
        mac.isDefault = true
        #expect(problem(org, [mac])?.contains("cannot be the default") == true)
        mac.isDefault = false
        mac.arch = .x64
        #expect(problem(org, [environment(), mac])?.contains("ARM64 only") == true)
    }
}
