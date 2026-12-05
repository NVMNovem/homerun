import Testing
@testable import HomerunCore

@Suite struct ReconcilerTests {
    @Test func removesOwnOrphansKeepsForeignRunnersAndResetsTheVariable() async {
        let registry = FakeRegistry(), host = FakeHost()
        await host.setLeftovers(2)
        let org = RunnerTarget.organization("o")
        await registry.setListed([
            RegisteredRunner(id: 1, name: "homerun-mac1-aaaa"),
            RegisteredRunner(id: 2, name: "homerun-mac2-bbbb"),
            RegisteredRunner(id: 3, name: "someone-elses-runner"),
        ], at: org)
        let report = await Reconciler(registry: registry, host: host, machineID: "mac1",
                                      scope: .organization(name: "o", runnerGroupID: 7),
                                      fallbackVariable: FallbackVariable()).run()
        #expect(report.removedRunners == ["homerun-mac1-aaaa"])
        #expect(report.foreignRunners == ["homerun-mac2-bbbb"])
        #expect(report.removedLeftovers == 2)
        #expect(report.variableReset)
        #expect(await registry.removed == [1])
        #expect(await registry.variables == ["ubuntu-24.04"])
    }

    @Test func withoutTheVariableNothingIsWritten() async {
        let registry = FakeRegistry()
        let report = await Reconciler(registry: registry, host: FakeHost(), machineID: "m",
                                      scope: .repositories(["o/a", "o/b"]), fallbackVariable: nil).run()
        #expect(!report.variableReset)
        #expect(await registry.variables.isEmpty)
    }
}
