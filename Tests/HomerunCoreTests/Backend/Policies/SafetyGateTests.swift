import Testing
@testable import HomerunCore

@Suite struct SafetyGateTests {
    @Test func aPublicRepositoryIsRefusedWithTheUIText() {
        let decision = SafetyGate.decide(repository: RepositoryFacts(fullName: "o/r", visibility: .public))
        guard case let .refuse(text) = decision else { Issue.record("expected refuse"); return }
        #expect(text.contains("anyone on the internet"))
        #expect(text.contains("only serves private repositories"))
    }

    @Test func aPrivateOrInternalRepositoryIsAllowed() {
        #expect(SafetyGate.decide(repository: RepositoryFacts(fullName: "o/r", visibility: .private)) == .allow)
        #expect(SafetyGate.decide(repository: RepositoryFacts(fullName: "o/r", visibility: .internal)) == .allow)
    }

    @Test func forkPullRequestWorkflowsOnAPrivateRepositoryWarn() {
        let decision = SafetyGate.decide(repository: RepositoryFacts(fullName: "o/r", visibility: .private, forkPullRequestWorkflows: true))
        guard case .warn = decision else { Issue.record("expected warn"); return }
    }

    @Test func anOverrideServesAPublicRepositoryWithAWarning() {
        let decision = SafetyGate.decide(repository: RepositoryFacts(fullName: "o/r", visibility: .public), override: true)
        guard case let .warn(text) = decision else { Issue.record("expected warn"); return }
        #expect(text.contains("Fork pull requests are still not supported"))
    }

    @Test func aGroupThatAllowsPublicRepositoriesIsRefused() {
        let open = RunnerGroupFacts(id: 1, name: "Default", allowsPublicRepositories: true)
        guard case let .refuse(text) = SafetyGate.decide(group: open) else { Issue.record("expected refuse"); return }
        #expect(text.contains("Default"))
        #expect(SafetyGate.decide(group: RunnerGroupFacts(id: 2, name: "Homerun", allowsPublicRepositories: false)) == .allow)
    }
}
