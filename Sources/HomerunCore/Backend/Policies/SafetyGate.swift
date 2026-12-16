import Foundation

/// Decides whether this Mac may register a runner where it is asked to. A job is untrusted code
/// from anyone who can push to a served repository, so public repositories and runner groups that
/// allow them are refused. The checks are layered: GitHub's runner group setting and our own read
/// of it before every registration.
public enum SafetyGate {
    public static let publicRepositoryText = """
        A public repository lets anyone on the internet open a pull request whose workflow runs on \
        your Mac. Homerun only serves private repositories unless you change this.
        """

    public enum Decision: Equatable, Sendable {
        case allow
        /// Allowed, with something the person should know.
        case warn(String)
        case refuse(String)
    }

    /// For a repository (personal accounts, repo-level runners).
    /// - Parameter override: the person allowed this public repository with a typed confirmation.
    public static func decide(repository: RepositoryFacts, override: Bool = false) -> Decision {
        if repository.visibility == .public {
            guard override else { return .refuse("\(repository.fullName): \(publicRepositoryText)") }
            return .warn("\(repository.fullName) is public and served by your override. Fork pull requests are still not supported.")
        }
        if repository.forkPullRequestWorkflows == true {
            return .warn("\(repository.fullName) runs workflows from fork pull requests. Anyone who can fork it can run code on your Mac.")
        }
        return .allow
    }

    /// For an organisation's runner group.
    public static func decide(group: RunnerGroupFacts) -> Decision {
        if group.allowsPublicRepositories {
            return .refuse("""
                The runner group “\(group.name)” allows public repositories. \(publicRepositoryText) \
                Turn off “Allow public repositories” for the group on GitHub.
                """)
        }
        return .allow
    }
}

public struct RepositoryFacts: Sendable, Equatable {
    public enum Visibility: String, Sendable { case `public`, `private`, `internal` }
    public var fullName: String
    public var visibility: Visibility
    /// Nil when the API does not say (the setting is not exposed for every account type).
    public var forkPullRequestWorkflows: Bool?

    public init(fullName: String, visibility: Visibility, forkPullRequestWorkflows: Bool? = nil) {
        self.fullName = fullName
        self.visibility = visibility
        self.forkPullRequestWorkflows = forkPullRequestWorkflows
    }
}

public struct RunnerGroupFacts: Sendable, Equatable, Codable, Hashable {
    public var id: Int
    public var name: String
    public var allowsPublicRepositories: Bool

    public init(id: Int, name: String, allowsPublicRepositories: Bool) {
        self.id = id
        self.name = name
        self.allowsPublicRepositories = allowsPublicRepositories
    }
}
