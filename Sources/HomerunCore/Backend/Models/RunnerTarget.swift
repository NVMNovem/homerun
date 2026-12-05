import Foundation

/// Where a runner registers. Organisations get org-level runners in a runner group; personal
/// accounts get repo-level runners, one repository per runner.
public enum RunnerTarget: Sendable, Hashable, Codable, CustomStringConvertible {
    case organization(String)
    case repository(owner: String, name: String)

    /// The REST path prefix the runner and variable endpoints hang off.
    public var apiPrefix: String {
        switch self {
        case let .organization(org): "/orgs/\(org)"
        case let .repository(owner, name): "/repos/\(owner)/\(name)"
        }
    }

    public var description: String {
        switch self {
        case let .organization(org): org
        case let .repository(owner, name): "\(owner)/\(name)"
        }
    }

    /// Parses `owner/name`.
    public init?(repository: String) {
        let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        self = .repository(owner: String(parts[0]), name: String(parts[1]))
    }
}

/// What this Mac serves: an organisation through one runner group (warm runners), or a list of
/// picked repositories (runners started on demand for queued jobs).
public enum RunnerScope: Sendable, Equatable, Codable {
    case organization(name: String, runnerGroupID: Int)
    case repositories([String])

    public var targets: [RunnerTarget] {
        switch self {
        case let .organization(name, _): [.organization(name)]
        case let .repositories(list): list.compactMap(RunnerTarget.init(repository:))
        }
    }

    /// Repo runners have no runner group of their own; GitHub expects the default, id 1.
    public var runnerGroupID: Int {
        switch self {
        case let .organization(_, id): id
        case .repositories: 1
        }
    }

    public var isOrganization: Bool {
        if case .organization = self { true } else { false }
    }
}
