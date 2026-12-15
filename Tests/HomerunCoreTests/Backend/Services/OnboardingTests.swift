import Foundation
import Testing
@testable import HomerunCore

@Suite struct OnboardingTests {
    let configuration = PoolConfiguration(scope: .organization(name: "Funico", runnerGroupID: 3),
                                          environments: [RunnerEnvironment(name: "default", rootfs: "/i.ext4")])

    func step(local: SystemFacts = SystemFacts(), agent: SystemFacts? = SystemFacts(), registered: Bool = true,
              configuration: PoolConfiguration?? = .none) -> OnboardingStep {
        Onboarding.step(localFacts: local, agentFacts: agent, agentRegistered: registered,
                        configuration: configuration ?? self.configuration)
    }

    @Test func aMacThatCannotRunHomerunStopsAtTheSystemCheck() {
        #expect(step(local: SystemFacts(macOSMajorVersion: 15)) == .systemCheck)
        #expect(step(local: SystemFacts(isAppleSilicon: false)) == .systemCheck)
        #expect(step(local: SystemFacts(memoryBytes: 8 * .gibibyte)) == .systemCheck)
        #expect(step(local: SystemFacts(freeDiskBytes: 5 * .gibibyte)) == .systemCheck)
        #expect(step(local: SystemFacts(helperPresent: false)) == .systemCheck)
        #expect(Onboarding.blockers(SystemFacts(freeDiskBytes: 5 * .gibibyte)).map(\.name) == ["Disk"])
    }

    @Test func checksTheAppCannotFixDoNotBlock() {
        // Credential, environments and the agent are later steps; battery is only a warning.
        #expect(Onboarding.blockers(SystemFacts(environments: [:], agentReachable: false, credential: .none, onBattery: true)).isEmpty)
    }

    @Test func eachMissingPieceIsItsOwnStepInOrder() {
        #expect(step(local: SystemFacts(kernelPresent: false), agent: nil, registered: false) == .agent)
        #expect(step(registered: false) == .agent)
        #expect(step(agent: nil) == .agent)
        #expect(step(local: SystemFacts(kernelPresent: false)) == .kernel)
        #expect(step(agent: SystemFacts(credential: .none)) == .github)
        #expect(step(agent: SystemFacts(environments: [:], credential: .service), configuration: .some(nil)) == .scope)
        #expect(step(agent: SystemFacts(environments: ["default": false])) == .image)
        #expect(step() == .done)
    }

    @Test func aMacSetUpWithTheCLISkipsTheFirstRun() {
        #expect(step(agent: SystemFacts(environments: ["default": true], credential: .service)) == .done)
    }

    @Test func theProgressListShowsOnlyWhatMatters() {
        #expect(Onboarding.visibleSteps(current: .github) == [.agent, .kernel, .github, .scope, .image])
        #expect(Onboarding.visibleSteps(current: .systemCheck).first == .systemCheck)
    }
}
