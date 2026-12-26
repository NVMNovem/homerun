import ArgumentParser
import Foundation
import HomerunCore

struct Environments: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Environments and their image builds.",
        subcommands: [EnvironmentsList.self, EnvironmentsAddMac.self], defaultSubcommand: EnvironmentsList.self)
}

struct EnvironmentsList: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "list", abstract: "List environments and their image builds (change them in the Homerun app).")

    func run() async throws {
        let env = CLIEnvironment.current
        guard let configuration = try await env.connection.configuration() else {
            throw fail("nothing is set up yet. Run `homerun setup`.")
        }
        let facts = try? await env.connection.systemFacts()
        let builds = (try? await env.connection.status())?.builds ?? []
        for e in configuration.environments {
            let present = facts?.environments[e.name].map { $0 ? "" : (e.hasImage ? "  (image missing)" : "  (not built yet)") } ?? ""
            env.output.line("\(e.name)\(e.isDefault ? " (default)" : "")  \(e.os.label) \(e.arch.label)  "
                + "\(e.cpus) CPUs, \(describe(e.memoryBytes))  label \(e.label)\(present)")
            if let recipe = e.recipe, let mac = recipe.macOS {
                let parts = [mac.xcode.map(MacRecipe.xcodeName) ?? "Command Line Tools"] + mac.simulators.map { "\($0) simulator" }
                env.output.line("  recipe: \(parts.joined(separator: ", "))\(mac.homebrewPackages.isEmpty ? "" : ", packages " + mac.homebrewPackages.joined(separator: " "))\(recipe.script.isEmpty ? "" : ", your script")")
            } else if let recipe = e.recipe {
                let swift = recipe.swiftVersions.isEmpty ? "no Swift" : "Swift " + recipe.swiftVersions.joined(separator: ", ")
                env.output.line("  recipe: \(swift)\(recipe.aptPackages.isEmpty ? "" : ", packages " + recipe.aptPackages.joined(separator: " "))\(recipe.script.isEmpty ? "" : ", your script")")
            }
            if let built = e.built {
                env.output.line("  built: \(built.macOSVersion.map { "macOS \($0), " } ?? "")runner \(built.runnerVersion), \(describe(built.allocatedBytes)) on disk, \(built.builtAt.formatted(date: .abbreviated, time: .shortened))")
            }
            if e.hasImage { env.output.line("  image: \(e.rootfs)") }
            if let build = builds.first(where: { $0.environment == e.name }) {
                env.output.line("  build: \(build.phase.rawValue)\(build.detail.map { ", \($0)" } ?? "")  (homerun logs \(ImageBuild.logName(e.name)))")
            }
        }
    }
}

/// For Macs without a screen; the app's Environments screen does the same.
struct EnvironmentsAddMac: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "add-macos",
        abstract: "Add a macOS environment and build its image.",
        discussion: """
            homerun environments add-macos --xcode ~/Downloads/Xcode_26.2.xip --simulator iOS
            Download Xcode's .xip from developer.apple.com first; without --xcode the image has the
            Command Line Tools. The first build downloads macOS from Apple (about 25 GB).
            """)

    @Option(help: "Name; jobs can pick the environment with the label homerun-<name>.") var name = "macos"
    @Option(help: "Xcode's .xip from developer.apple.com.") var xcode: String?
    @Option(name: .customLong("simulator"), help: "Simulator to install: \(MacRecipe.simulatorPlatforms.joined(separator: ", ")). Repeat for more.")
    var simulators: [String] = []
    @Option(name: .customLong("brew"), help: "Homebrew package to install. Repeat for more.") var packages: [String] = []
    @Option(name: .customLong("macos"), help: "Oldest macOS to build on, like 27.1 (default: what this Mac downloaded before, else the newest).")
    var minimumMacOS: String?
    @Option(help: "Virtual CPUs per VM.") var cpus: Int?
    @Option(name: .customLong("memory-gb"), help: "Memory per VM in GB.") var memoryGB: Int?

    func run() async throws {
        let env = CLIEnvironment.current
        guard let configuration = try await env.connection.configuration() else {
            throw fail("nothing is set up yet. Run `homerun setup`.")
        }
        let facts = try await env.connection.systemFacts()
        if let problem = MacRecipe.hostProblem(macOSMajorVersion: facts.macOSMajorVersion) { throw fail(problem) }
        let budget = MemoryBudget(installedBytes: facts.memoryBytes)
        var draft = EnvironmentDraft(budget: budget, swift: SwiftRelease.fallback.version)
        draft.name = name
        draft.os = .macOS
        draft.packages = packages.joined(separator: " ")
        draft.minimumMacOS = minimumMacOS ?? ""
        if let cpus { draft.cpus = cpus }
        if let memoryGB { draft.memoryGB = memoryGB }
        if let bad = simulators.first(where: { !MacRecipe.simulatorPlatforms.contains($0) }) {
            throw fail("\(bad) is not a simulator platform (\(MacRecipe.simulatorPlatforms.joined(separator: ", ")))")
        }
        if xcode == nil && !simulators.isEmpty { throw fail("simulators need --xcode") }
        draft.simulators = Set(simulators)
        let archive = xcode.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).path }
        if let archive, !env.fileExists(archive) { throw fail("no file at \(archive)") }
        draft.xcode = archive
        if let problem = draft.problem(existing: configuration.environments, budget: budget) ?? ConfigurationFile.problem(in: draft.apply(to: configuration)) {
            throw fail(problem)
        }
        if let archive { draft.xcode = try XcodeArchive.adopt(archive, into: env.xcodeFolder) }
        try await env.connection.setConfiguration(draft.apply(to: configuration))
        env.output.line("Building the \(name) image in the background; follow it with `homerun environments` and `homerun logs \(ImageBuild.logName(name))`.")
        env.output.line("If macOS asks whether Homerun may find devices on your local network, allow it: that is how it reaches the VM while building.")
        env.output.line("Jobs pick it with: runs-on: [self-hosted, \(LabelPolicy.macProduct)]")
    }
}
