import Foundation

/// The app's "what to serve" form before it is saved: validated into a ``PoolConfiguration`` the
/// same way `homerun setup` validates its options.
public struct ScopeDraft: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable, Identifiable {
        case organization, repositories
        public var id: String { rawValue }
    }

    public var kind: Kind
    public var organization: String
    public var runnerGroup: String
    /// One `OWNER/NAME` per line (commas and spaces also separate).
    public var repositories: String

    public init(kind: Kind = .organization, organization: String = "", runnerGroup: String = "",
                repositories: String = "") {
        self.kind = kind
        self.organization = organization
        self.runnerGroup = runnerGroup
        self.repositories = repositories
    }

    /// Fills the form from what is set up now, to change it.
    public init(_ configuration: PoolConfiguration) {
        switch configuration.scope {
        case let .organization(name, group):
            self.init(kind: .organization, organization: name, runnerGroup: String(group))
        case let .repositories(list):
            self.init(kind: .repositories, repositories: list.joined(separator: "\n"))
        }
    }

    public var repositoryList: [String] {
        repositories.split(whereSeparator: { $0 == "\n" || $0 == "," || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// What is wrong, for a person; nil when the form can be saved.
    public var problem: String? {
        switch kind {
        case .organization:
            let name = organization.trimmingCharacters(in: .whitespaces)
            if name.isEmpty { return "Enter the organisation's name." }
            if name.contains("/") || name.contains(" ") { return "\(name) is not an organisation name." }
            guard let group = Int(runnerGroup.trimmingCharacters(in: .whitespaces)), group >= 1 else {
                return "Enter the id of a runner group limited to private repositories."
            }
        case .repositories:
            let list = repositoryList
            if list.isEmpty { return "Enter at least one repository as OWNER/NAME." }
            if let bad = list.first(where: { RunnerTarget(repository: $0) == nil }) { return "\(bad) is not OWNER/NAME." }
        }
        return nil
    }

    public var scope: RunnerScope? {
        guard problem == nil else { return nil }
        switch kind {
        case .organization:
            return .organization(name: organization.trimmingCharacters(in: .whitespaces),
                                 runnerGroupID: Int(runnerGroup.trimmingCharacters(in: .whitespaces))!)
        case .repositories:
            return .repositories(repositoryList)
        }
    }

    /// The configuration to save. Keeps everything else of `existing`; a first setup gets one
    /// default environment sized for this Mac, whose image Homerun builds with `swift`.
    public func configuration(existing: PoolConfiguration?, budget: MemoryBudget, swift: String) -> PoolConfiguration? {
        guard let scope else { return nil }
        if var configuration = existing {
            configuration.scope = scope
            return configuration
        }
        let size = budget.defaultLinuxVM
        return PoolConfiguration(scope: scope, environments: [
            RunnerEnvironment(name: "default", rootfs: "", cpus: size.cpus, memoryBytes: size.memoryBytes,
                              recipe: EnvironmentRecipe(swiftVersions: [swift])),
        ])
    }

    /// Shown next to the form, so nobody serves something they did not mean to.
    public static let safetyText = """
        Homerun only serves private repositories. Runner groups that allow public repositories are \
        refused, because anyone could run code on this Mac through a pull request. Every job runs in \
        a fresh Linux VM that is thrown away afterwards.
        """
}
