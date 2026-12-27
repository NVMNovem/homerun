import Foundation
import Testing
@testable import HomerunCore

@Suite struct DoctorTests {
    func outcome(_ name: String, _ facts: SystemFacts, now: Date = Date()) -> DoctorCheck.Outcome? {
        Doctor.check(facts, now: now).first { $0.name == name }?.outcome
    }

    @Test func aHealthyMacPassesEverything() {
        #expect(Doctor.check(SystemFacts()).allSatisfy { $0.outcome == .ok })
    }

    @Test func eachProblemIsNamed() {
        #expect(outcome("Mac", SystemFacts(macOSMajorVersion: 15)) == .failure)
        #expect(outcome("Mac", SystemFacts(isAppleSilicon: false)) == .failure)
        #expect(outcome("Memory", SystemFacts(memoryBytes: 8 * gib)) == .failure)
        #expect(outcome("Disk", SystemFacts(freeDiskBytes: 10 * gib)) == .failure)
        #expect(outcome("Kernel", SystemFacts(kernelPresent: false)) == .failure)
        #expect(outcome("Environment lean", SystemFacts(environments: ["lean": false])) == .failure)
        #expect(outcome("Environments", SystemFacts(environments: [:])) == .failure)
        #expect(outcome("GitHub access", SystemFacts(credential: .none)) == .failure)
        #expect(outcome("Agent", SystemFacts(agentReachable: false)) == .failure)
        #expect(outcome("Power", SystemFacts(onBattery: true)) == .warning)
        #expect(outcome("Power", SystemFacts(onBattery: true, batteryPercent: 60, servesOnBattery: true)) == .ok)
        #expect(outcome("Power", SystemFacts(onBattery: true, batteryPercent: 10, servesOnBattery: true)) == .warning)
        #expect(outcome("Configuration", SystemFacts(configurationProblem: "bad")) == .failure)
    }

    @Test func anExpiringTokenWarnsAndAnExpiredOneFails() {
        let now = Date()
        #expect(outcome("GitHub access", SystemFacts(tokenExpiresAt: now.addingTimeInterval(5 * 86_400)), now: now) == .warning)
        #expect(outcome("GitHub access", SystemFacts(tokenExpiresAt: now.addingTimeInterval(-60)), now: now) == .failure)
        #expect(outcome("GitHub access", SystemFacts(tokenExpiresAt: now.addingTimeInterval(60 * 86_400)), now: now) == .ok)
    }

    @Test func anAgentFromAnotherAppOrBuildFails() {
        let client = AgentClient(build: "Homerun 0.0.3 (build 31)", bundle: "/Users/me/Applications/Homerun.app")
        let same = SystemFacts(agentBuild: client.build, agentBundle: client.bundle)
        #expect(client.mismatch(same) == nil)
        #expect(Doctor.check(same, client: client).allSatisfy { $0.outcome == .ok })

        let old = SystemFacts()
        #expect(client.mismatch(old)?.contains("an older Homerun") == true)
        #expect(Doctor.check(old, client: client).first { $0.name == "Agent version" }?.outcome == .failure)

        let elsewhere = SystemFacts(agentBuild: client.build, agentBundle: "/Users/me/src/homerun/.build/Homerun.app")
        #expect(client.mismatch(elsewhere)?.contains(".build/Homerun.app") == true)
        // Updated on disk while this process kept running: reopen, no reset.
        let stale = AgentClient(build: client.build, bundle: client.bundle, installedBuild: "Homerun 0.0.4 (build 32)")
        let updatedAgent = SystemFacts(agentBuild: "Homerun 0.0.4 (build 32)", agentBundle: client.bundle)
        #expect(stale.mismatch(updatedAgent)?.contains("Quit Homerun and open it again") == true)
        #expect(stale.mismatch(updatedAgent)?.contains("agent reset") == false)
        // Without a client (tests, older callers) nothing is compared.
        #expect(Doctor.check(old).allSatisfy { $0.outcome == .ok })
    }
}

