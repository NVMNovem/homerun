import Foundation
import Testing
@testable import HomerunCore

@Suite struct ServingPolicyTests {
    @Test func servesAndKeepsAwakeOnACWhenCool() {
        for thermal in [PowerState.Thermal.nominal, .fair] {
            let d = ServingPolicy.decide(PowerState(onBattery: false, thermal: thermal))
            #expect(d.serves && d.keepAwake)
        }
    }

    @Test func pausesOnBatteryInSleepAndWhenHot() {
        let battery = ServingPolicy.decide(PowerState(onBattery: true))
        #expect(!battery.serves && !battery.keepAwake)
        #expect(battery.pauseReason?.contains("battery") == true)
        #expect(ServingPolicy.decide(PowerState(sleeping: true)).pauseReason?.contains("sleep") == true)
        for thermal in [PowerState.Thermal.serious, .critical] {
            let d = ServingPolicy.decide(PowerState(thermal: thermal))
            #expect(!d.serves && !d.keepAwake)
        }
        // Sleep wins over everything else: it is what happens next.
        #expect(ServingPolicy.decide(PowerState(onBattery: true, thermal: .critical, sleeping: true))
            .pauseReason?.contains("sleep") == true)
    }
}

@Suite struct PausedSummaryTests {
    let configuration = PoolConfiguration(scope: .repositories(["vdk/app"]), environments: [environment()])

    @Test func aPausedPoolSaysWhy() {
        let idle = StatusSummary.make(status: RunnerPoolStatus(serving: true, paused: "On battery."),
                                      facts: SystemFacts(credential: .token), configuration: configuration)
        #expect(idle.title == "Paused" && idle.detail == "On battery.")
        let busy = RunnerPoolStatus(serving: true, runners: [RunnerSnapshot(name: "r", environment: "default", target: "vdk/app",
                                                                           state: .busy, memoryBytes: 8 * gib, startedAt: Date())],
                                    budgetBytes: 10 * gib, usedBytes: 8 * gib, paused: "On battery.")
        let summary = StatusSummary.make(status: busy, facts: SystemFacts(credential: .token), configuration: configuration)
        #expect(summary.title == "Running 1 job")
        #expect(summary.detail?.contains("No new jobs: On battery.") == true)
    }
}
