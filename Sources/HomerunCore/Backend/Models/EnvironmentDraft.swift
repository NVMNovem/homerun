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
    /// Linux or macOS. Chosen when the environment is added; fixed after.
    public var os: RunnerOS
    /// macOS: the Xcode `.xip` the person picked; the app copies it when saving.
    public var xcode: String?
    public var simulators: Set<String>
    /// macOS: empty for the macOS this Mac already downloaded.
    public var minimumMacOS: String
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
        os = .linux
        xcode = nil
        simulators = []
        minimumMacOS = ""
        isNew = true
    }

    public init(_ environment: RunnerEnvironment) {
        let recipe = environment.recipe ?? EnvironmentRecipe()
        name = environment.name
        swiftVersions = Set(recipe.swiftVersions)
        defaultSwift = recipe.defaultSwift
        packages = (recipe.macOS?.homebrewPackages ?? recipe.aptPackages).joined(separator: " ")
        script = recipe.script
        cpus = environment.cpus
        memoryGB = Int(environment.memoryBytes / .gibibyte)
        isDefault = environment.isDefault
        arch = environment.arch
        os = environment.os
        xcode = recipe.macOS?.xcode
        simulators = Set(recipe.macOS?.simulators ?? [])
        minimumMacOS = recipe.macOS?.minimumMacOS ?? ""
        isNew = false
    }

    public var recipe: EnvironmentRecipe {
        let packages = packages.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "," }).map(String.init)
        let script = script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : script
        if os == .macOS {
            let minimum = minimumMacOS.trimmingCharacters(in: .whitespaces)
            return EnvironmentRecipe(script: script, macOS: MacRecipe(
                xcode: xcode, simulators: xcode == nil ? [] : MacRecipe.simulatorPlatforms.filter(simulators.contains),
                homebrewPackages: packages, minimumMacOS: minimum.isEmpty ? nil : minimum))
        }
        let versions = swiftVersions.sorted(by: SwiftVersion.isOrderedBefore)
        return EnvironmentRecipe(
            swiftVersions: versions,
            defaultSwift: defaultSwift.flatMap { versions.contains($0) ? $0 : nil },
            aptPackages: packages, script: script)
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
        if os == .macOS && arch != .arm64 { return "macOS environments are ARM64 only." }
        if os == .linux && name == "macos" { return "The name macos is for a macOS environment." }
        if arch != .x64 && name == "x64" { return "The name x64 is for an X64 environment." }
        if let problem = recipe.problem { return problem }
        if os == .macOS && memoryGB < 4 { return "A macOS VM needs at least 4 GB." }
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
        var environment = existing ?? RunnerEnvironment(name: name, os: os, arch: arch, rootfs: "", isDefault: isDefault)
        environment.recipe = recipe
        environment.cpus = cpus
        environment.memoryBytes = UInt64(memoryGB) * .gibibyte
        return environment
    }

    /// What a macOS environment costs, shown next to the choice.
    public static let macLimits = """
        Every job gets a fresh macOS VM; macOS allows two of them at once on a Mac. The first build \
        downloads macOS from Apple (about 25 GB) and needs about 85 GB of free disk space, 110 GB \
        with Xcode. Jobs pick it with `homerun-macos` or its own label.
        """

    /// What an X64 environment costs, shown next to the choice and on the environment.
    public static let x64Limits = """
        Runs Intel (amd64) Linux binaries through Rosetta: builds are about 3 to 4 times slower than \
        ARM64, and Rosetta must be installed on this Mac (macOS offers it the first time). Jobs pick it \
        with `homerun-x64` or its own label.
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
