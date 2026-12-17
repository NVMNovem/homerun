import ArgumentParser
import Foundation
import HomerunCore

/// `homerun setup`: what to serve and with which image, then registers and starts the agent. For
/// headless Macs; the app's first run does the same with a guide.
struct Setup: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Choose what this Mac serves and start the agent.",
        discussion: """
            Organisation:   homerun setup --org NVMNovem --runner-group 3
            Repositories:   homerun setup --repo vdk/app --repo vdk/site --swift 6.2.4
            Homerun builds the default image (Ubuntu 24.04, the GitHub runner, Swift) in the background;
            see `homerun environments`. --image uses a golden ext4 made elsewhere instead.
            Then sign in with `homerun sign-in`, or add a token with `homerun token set`.
            """)

    @Option(help: "Organisation to serve with warm runners in a runner group.") var org: String?
    @Option(name: .customLong("runner-group"), help: "Runner group id (limited to private repositories).") var runnerGroup: Int?
    @Option(name: .customLong("repo"), help: "Repository OWNER/NAME to serve on demand. Repeat for more.") var repos: [String] = []
    @Option(help: "Swift toolchain for the default image. Repeat for more (default: \(SwiftRelease.fallback.version)).")
    var swift: [String] = []
    @Option(help: "A golden ext4 made elsewhere, instead of an image Homerun builds.") var image: String?
    @Option(help: "Virtual CPUs per VM (default: this Mac's default size).") var cpus: Int?
    @Option(name: .customLong("memory-gb"), help: "Memory per VM in GB (default: this Mac's default size).") var memoryGB: Int?
    @Option(name: .customLong("label"), help: "Extra runner label. Repeat for more.") var labels: [String] = []
    @Flag(name: .customLong("routing-variable"), help: "Maintain the HOMERUN_RUNNER variable for `vars.HOMERUN_RUNNER || 'ubuntu-24.04'`.")
    var routingVariable = false
    @Flag(help: "Write the HOMERUN_HEARTBEAT variable every minute for the NVMNovem/homerun-route action (token path; see `homerun route`).")
    var heartbeat = false

    func validate() throws {
        switch (org, repos.isEmpty) {
        case (nil, true): throw ValidationError("Give --org with --runner-group, or one or more --repo.")
        case (.some, false): throw ValidationError("Give --org or --repo, not both.")
        case (.some, true) where runnerGroup == nil:
            throw ValidationError("--org needs --runner-group: a group limited to private repositories.")
        default: break
        }
        for repo in repos where RunnerTarget(repository: repo) == nil {
            throw ValidationError("\(repo) is not OWNER/NAME.")
        }
        if let cpus, cpus < 1 { throw ValidationError("--cpus must be at least 1.") }
        if let memoryGB, memoryGB < 2 { throw ValidationError("--memory-gb must be at least 2.") }
        if image != nil && !swift.isEmpty { throw ValidationError("Give --swift or --image, not both.") }
        if let problem = EnvironmentRecipe(swiftVersions: swift).problem { throw ValidationError(problem) }
    }

    func run() async throws {
        let env = CLIEnvironment.current
        let path = image.map { ($0 as NSString).expandingTildeInPath } ?? ""
        if image != nil, !env.fileExists(path) { throw fail("no image at \(path)") }

        try await ensureAgent(env)
        let facts = try await env.connection.systemFacts()
        let budget = MemoryBudget(installedBytes: facts.memoryBytes)
        let scope: RunnerScope = org.map { .organization(name: $0, runnerGroupID: runnerGroup!) } ?? .repositories(repos)
        let environment = RunnerEnvironment(
            name: "default", rootfs: path, cpus: cpus ?? budget.defaultLinuxVM.cpus,
            memoryBytes: memoryGB.map { UInt64($0) * .gibibyte } ?? budget.defaultLinuxVM.memoryBytes,
            recipe: image == nil ? EnvironmentRecipe(swiftVersions: swift.isEmpty ? [SwiftRelease.fallback.version] : swift) : nil)
        guard budget.fits(environment.memoryBytes, alreadyUsed: 0) else {
            throw fail("a \(describe(environment.memoryBytes)) VM does not fit this Mac's \(describe(budget.budgetBytes)) budget")
        }
        let configuration = PoolConfiguration(
            scope: scope, environments: [environment], extraLabels: labels,
            fallbackVariable: routingVariable ? FallbackVariable() : nil,
            heartbeatVariable: heartbeat ? HeartbeatVariable() : nil)
        try await env.connection.setConfiguration(configuration)

        let labelsText = LabelPolicy.labels(for: environment, extra: labels).joined(separator: ", ")
        switch scope {
        case let .organization(name, group):
            env.output.line("Serving \(name) through runner group \(group) with warm runners.")
        case let .repositories(list):
            env.output.line("Serving \(list.joined(separator: ", ")) on demand (checked every 20 s).")
        }
        env.output.line("Runners get: \(labelsText)")
        env.output.line("VM size: \(environment.cpus) CPUs, \(describe(environment.memoryBytes)).")
        if let recipe = environment.recipe {
            env.output.line("Building the image with Swift \(recipe.swiftVersions.joined(separator: ", ")) in the background (about ten minutes the first time); see `homerun environments`.")
        }
        if facts.credential == .none {
            env.output.line("Next: `homerun sign-in` (Novem's shared service), or add a fine-grained token with `homerun token set` and run `homerun start`.")
        } else {
            try await env.connection.start()
            env.output.line("Started. See `homerun status`.")
        }
    }
}
