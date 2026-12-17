import Foundation

/// The Environments screen's editor before it is saved: toolchains, packages, the person's own
/// script and the VM size, validated into a ``RunnerEnvironment``.
public struct EnvironmentDraft: Sendable, Equatable, Identifiable {
    public var id: String { isNew ? "new environment" : name }
    public var name: String
    public var swiftVersions: Set<String>
    /// Nil: the newest selected toolchain.
    public var defaultSwift: String?
    /// Space or line separated.
    public var packages: String
    public var script: String
    public var cpus: Int
    public var memoryGB: Int
    public var isDefault: Bool
    /// x64 (amd64) runs through Rosetta (M3.5). Chosen when the environment is added; fixed after.
    public var arch: RunnerArch
    /// Editing an existing environment (its name is fixed).
    public var isNew: Bool

    /// A new extra environment, sized for this Mac.
    public init(budget: MemoryBudget, swift: String) {
        let size = budget.defaultLinuxVM
        name = ""
        swiftVersions = [swift]
        defaultSwift = nil
        packages = ""
        script = ""
        cpus = size.cpus
        memoryGB = Int(size.memoryBytes / .gibibyte)
        isDefault = false
        arch = .arm64
        isNew = true
    }

    public init(_ environment: RunnerEnvironment) {
        let recipe = environment.recipe ?? EnvironmentRecipe()
        name = environment.name
        swiftVersions = Set(recipe.swiftVersions)
        defaultSwift = recipe.defaultSwift
        packages = recipe.aptPackages.joined(separator: " ")
        script = recipe.script
        cpus = environment.cpus
        memoryGB = Int(environment.memoryBytes / .gibibyte)
        isDefault = environment.isDefault
        arch = environment.arch
        isNew = false
    }

    public var recipe: EnvironmentRecipe {
        let versions = swiftVersions.sorted(by: SwiftVersion.isOrderedBefore)
        return EnvironmentRecipe(
            swiftVersions: versions,
            defaultSwift: defaultSwift.flatMap { versions.contains($0) ? $0 : nil },
            aptPackages: packages.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "," }).map(String.init),
            script: script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : script)
    }

    /// What is wrong, for a person; nil when it can be saved.
    public func problem(existing: [RunnerEnvironment], budget: MemoryBudget) -> String? {
        if isNew {
            if !ConfigurationFile.isEnvironmentName(name) {
                return "Name it with lowercase letters, digits and dashes, starting with a letter."
            }
            if existing.contains(where: { $0.name.lowercased() == name.lowercased() }) { return "There is already an environment called \(name)." }
        }
        if !isNew, let current = existing.first(where: { $0.name == name }), current.arch != arch {
            return "An environment's architecture cannot change. Add a new environment for \(arch.label)."
        }
        if arch == .x64 && isDefault {
            return "The default environment runs natively (ARM64). Add an X64 environment as an extra one."
        }
        if let problem = recipe.problem { return problem }
        if cpus < 1 { return "A VM needs at least one CPU." }
        if memoryGB < 2 { return "A VM needs at least 2 GB." }
        if !budget.fits(UInt64(memoryGB) * .gibibyte, alreadyUsed: 0) {
            return "\(memoryGB) GB does not fit this Mac's \(gigabytes(budget.budgetBytes)) budget for jobs."
        }
        return nil
    }

    /// The environment to save. Keeps the image and build record of `existing`, so the old image
    /// serves until the new one is built.
    public func environment(existing: RunnerEnvironment?) -> RunnerEnvironment {
        var environment = existing ?? RunnerEnvironment(name: name, arch: arch, rootfs: "", isDefault: isDefault)
        environment.recipe = recipe
        environment.cpus = cpus
        environment.memoryBytes = UInt64(memoryGB) * .gibibyte
        return environment
    }

    /// What an X64 environment costs, shown next to the choice and on the environment.
    public static let x64Limits = """
        Runs Intel (amd64) Linux binaries through Rosetta: builds are about 3 to 4 times slower than \
        ARM64, and Rosetta must be installed on this Mac (macOS offers it the first time). Jobs pick it \
        with `X64` or its own label.
        """

    /// `configuration` with this environment added or replaced.
    public func apply(to configuration: PoolConfiguration) -> PoolConfiguration {
        var configuration = configuration
        if let index = configuration.environments.firstIndex(where: { $0.name == name }) {
            configuration.environments[index] = environment(existing: configuration.environments[index])
        } else {
            configuration.environments.append(environment(existing: nil))
        }
        return configuration
    }
}
