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
    /// The golden ext4 image of the default environment.
    public var imagePath: String

    public init(kind: Kind = .organization, organization: String = "", runnerGroup: String = "",
                repositories: String = "", imagePath: String = "") {
        self.kind = kind
        self.organization = organization
        self.runnerGroup = runnerGroup
        self.repositories = repositories
        self.imagePath = imagePath
    }

    /// Fills the form from what is set up now, to change it.
    public init(_ configuration: PoolConfiguration) {
        let image = configuration.defaultEnvironment?.rootfs ?? ""
        switch configuration.scope {
        case let .organization(name, group):
            self.init(kind: .organization, organization: name, runnerGroup: String(group), imagePath: image)
        case let .repositories(list):
            self.init(kind: .repositories, repositories: list.joined(separator: "\n"), imagePath: image)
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
        if imagePath.trimmingCharacters(in: .whitespaces).isEmpty { return "Choose the runner image." }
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

    /// The configuration to save. Keeps everything else of `existing` (sizes, labels, extra
    /// environments, overrides); a first setup gets one default environment sized for this Mac.
    public func configuration(existing: PoolConfiguration?, budget: MemoryBudget) -> PoolConfiguration? {
        guard let scope else { return nil }
        let image = imagePath.trimmingCharacters(in: .whitespaces)
        guard var configuration = existing else {
            let size = budget.defaultLinuxVM
            return PoolConfiguration(scope: scope, environments: [
                RunnerEnvironment(name: "default", rootfs: image, cpus: size.cpus, memoryBytes: size.memoryBytes),
            ])
        }
        configuration.scope = scope
        if let index = configuration.environments.firstIndex(where: \.isDefault) ?? configuration.environments.indices.first {
            configuration.environments[index].rootfs = image
        } else {
            let size = budget.defaultLinuxVM
            configuration.environments = [RunnerEnvironment(name: "default", rootfs: image, cpus: size.cpus, memoryBytes: size.memoryBytes)]
        }
        return configuration
    }

    /// Shown next to the form, so nobody serves something they did not mean to.
    public static let safetyText = """
        Homerun only serves private repositories. Runner groups that allow public repositories are \
        refused, because anyone could run code on this Mac through a pull request. Every job runs in \
        a fresh Linux VM that is thrown away afterwards.
        """
}
