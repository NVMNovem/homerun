import Foundation
import HomerunCore

extension CLIEnvironment {
    /// Whether GitHub says `repository` (OWNER/NAME) is public, asked with the agent's own access.
    /// Nil when it cannot tell: not signed in, or its access does not list the repository.
    func isPublic(_ repository: String) async -> Bool? {
        guard case let .repository(owner, _)? = RunnerTarget(repository: repository) else { return nil }
        let known = try? await connection.repositories(owner: owner)
        return known?.first { $0.fullName.lowercased() == repository.lowercased() }.map { !$0.isPrivate }
    }

    /// What a workflow is checked against: this Mac's set-up, as far as the agent can say.
    func workflowContext(repository: String?) async -> WorkflowCheck.Context {
        let configuration = (try? await connection.configuration()) ?? nil
        var isPublic: Bool?
        if let repository { isPublic = await self.isPublic(repository) }
        return WorkflowCheck.Context(configuration: configuration, repositoryIsPublic: isPublic)
    }
}
