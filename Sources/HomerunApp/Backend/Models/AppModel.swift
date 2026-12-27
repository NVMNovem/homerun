import AppKit
import Foundation
import HomerunCore
import HomerunMac
import Observation

/// Everything the window and the menu bar show, refreshed from homerund over XPC. The app keeps no
/// state of its own: quitting it, or closing the window, leaves the agent serving.
@MainActor @Observable
final class AppModel {
    // From the agent (nil: not reachable).
    private(set) var status: RunnerPoolStatus?
    private(set) var agentFacts: SystemFacts?
    /// Why the last call to the agent failed, shown while it does not answer; nil when it did.
    private(set) var agentProblem: String?
    private(set) var configuration: PoolConfiguration?
    // Seen by the app itself.
    private(set) var localFacts: SystemFacts
    private(set) var agentRegistered: Bool
    /// The first refresh finished; until then the window does not decide between first run and
    /// the sidebar.
    private(set) var loaded = false

    /// A device-flow sign-in waiting for the person to enter the code on GitHub.
    private(set) var pendingSignIn: ServiceSignIn?
    /// The last failed action, for a person. Cleared by the next action.
    var lastError: String?
    /// An action is running; buttons that would start another one are disabled.
    private(set) var working = false

    var section: AppSection = .overview

    @ObservationIgnored private let paths = HomerunPaths.standard
    @ObservationIgnored private let registration = LaunchAgentRegistration()
    @ObservationIgnored private var connection: any AgentConnection = XPCAgentConnection()
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init() {
        localFacts = MacSystemFacts.gather(paths: .standard)
        agentRegistered = LaunchAgentRegistration().isRegistered
        startRefreshing()
        Task { await loadSwiftReleases() }
    }

    /// The first run reached its end once in this launch. After that the window keeps its sidebar
    /// even if the agent goes away for a moment; Overview says what is wrong.
    private(set) var firstRunFinished = false

    var showsFirstRun: Bool { !firstRunFinished && onboardingStep != .done }

    var summary: StatusSummary {
        StatusSummary.make(status: status, facts: agentFacts, configuration: configuration)
    }

    /// Why the agent launchd runs is not this app's (another copy of Homerun.app, another
    /// build); nil when it is, or when it cannot be asked.
    var agentMismatch: String? { agentFacts.flatMap { AgentClient.current.mismatch($0) } }

    var onboardingStep: OnboardingStep {
        if agentMismatch != nil { return .agent }
        return Onboarding.step(localFacts: localFacts, agentFacts: agentFacts, agentRegistered: agentRegistered,
                        configuration: configuration)
    }

    var checks: [DoctorCheck] { Doctor.check(agentFacts ?? localFacts, client: agentFacts == nil ? nil : .current) }

    var budget: MemoryBudget { MemoryBudget(installedBytes: localFacts.memoryBytes) }

    /// Where the bundled CLI is, for the Settings screen.
    var cliPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/homerun").path
    }

    // MARK: Refreshing

    /// Refreshes every 2 seconds while the app runs. Status is cheap; facts and configuration are
    /// read every fifth time, or right after an action.
    func startRefreshing() {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                await self?.refresh(full: tick % 5 == 0)
                tick += 1
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func refresh(full: Bool = true) async {
        agentRegistered = registration.isRegistered
        if full { localFacts = MacSystemFacts.gather(paths: paths) }
        // Each call on its own, so one failing (and saying why) does not hide what the others return.
        var problem: String?
        do { status = try await connection.status() } catch {
            status = nil
            problem = "status: \(error)"
        }
        if full || agentFacts == nil {
            do { agentFacts = try await connection.systemFacts() } catch {
                agentFacts = nil
                problem = problem ?? "system facts: \(error)"
            }
            do { configuration = try await connection.configuration() } catch {
                problem = problem ?? "configuration: \(error)"
            }
        }
        agentProblem = problem
        // An XPC connection that failed to look the agent up stays invalid; start afresh.
        if problem != nil { connection = XPCAgentConnection() }
        loaded = true
        if onboardingStep == .done { firstRunFinished = true }
    }

    /// Runs an action, shows its error, then refreshes everything.
    private func perform(_ action: @escaping @MainActor @Sendable () async throws -> Void) {
        guard !working else { return }
        working = true
        lastError = nil
        Task {
            do { try await action() } catch { lastError = "\(error)" }
            await refresh()
            working = false
        }
    }

    // MARK: Agent

    func registerAgent() {
        perform { [self] in
            try registration.register()
            // launchd starts the agent on demand; give it a moment before the next refresh.
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Registers the agent again from this app, as `homerun agent reset` does: launchd keeps
    /// running it from whichever Homerun.app registered it first. Running jobs stop.
    func resetAgent() {
        perform { [self] in
            try? registration.unregister()
            try? await Task.sleep(for: .seconds(1))
            try registration.register()
            for _ in 0..<10 {
                try? await Task.sleep(for: .seconds(1))
                if (try? await XPCAgentConnection().systemFacts()) != nil { return }
            }
            // Registered, but macOS did not start it: switching it off and on in Login Items does.
            registration.openLoginItems()
            throw AppError("macOS registered the agent but did not start it. Switch Homerun off and on again under System Settings, General, Login Items (opened for you).")
        }
    }

    func unregisterAgent() {
        perform { [self] in
            try? await connection.stop(drain: false)
            try registration.unregister()
        }
    }

    func startServing() { perform { [self] in try await connection.start() } }

    func stopServing(drain: Bool) { perform { [self] in try await connection.stop(drain: drain) } }

    /// Has the agent download the Linux kernel for job VMs (checksummed). Progress is in
    /// ``RunnerPoolStatus/kernelProgress``.
    func installKernel() {
        perform { [self] in try await connection.installKernel() }
    }

    // MARK: GitHub

    /// GitHub's device flow through a Homerun service: shows the code, opens GitHub, waits for the
    /// person. The session stays in the agent.
    func signIn(service: URL = ServiceAccount.sharedService) {
        perform { [self] in
            try ServiceAccount.validate(service)
            let signIn = try await connection.startServiceSignIn(service: service)
            pendingSignIn = signIn
            defer { pendingSignIn = nil }
            _ = NSWorkspace.shared.open(signIn.verificationURI)
            _ = try await connection.finishServiceSignIn()
            if try await connection.configuration() != nil { try await connection.start() }
        }
    }

    func copySignInCode() {
        guard let code = pendingSignIn?.userCode else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
    }

    func signOut() { perform { [self] in try await connection.signOutOfService() } }

    /// Hands a fine-grained token to the agent, which keeps it in the Keychain. The app keeps no
    /// copy.
    func saveToken(_ token: String) {
        let token = Redacted(token.trimmingCharacters(in: .whitespacesAndNewlines))
        perform { [self] in
            guard token.value.hasPrefix("github_pat_") || token.value.hasPrefix("ghp_") else {
                throw AppError("That does not look like a GitHub token (github_pat_… or ghp_…).")
            }
            try await connection.setToken(token)
            if try await connection.configuration() != nil { try await connection.start() }
        }
    }

    // MARK: Scope

    /// Saves what to serve and starts serving.
    func apply(_ draft: ScopeDraft) {
        perform { [self] in
            if let problem = draft.problem { throw AppError(problem) }
            let existing = try await connection.configuration()
            guard let configuration = draft.configuration(existing: existing, budget: budget, swift: newestSwift) else { return }
            if !registration.isRegistered { try registration.register() }
            try await connection.setConfiguration(configuration)
            try await connection.start()
        }
    }

    // MARK: Setup pickers

    /// Accounts to offer, organisations first; nil when the agent cannot list them (an older
    /// agent, or no GitHub access yet): setup then asks to type.
    func accountChoices() async -> [AccountChoice]? { try? await connection.accounts() }

    func runnerGroupChoices(_ organization: String) async throws -> [RunnerGroupFacts] {
        try await connection.runnerGroups(organization: organization)
    }

    func repositoryChoices(_ owner: String) async throws -> [RepositoryChoice] {
        try await connection.repositories(owner: owner)
    }

    // MARK: Environments

    /// Swift releases offered as toolchains, newest first (from swift.org; a fallback offline).
    private(set) var swiftReleases: [SwiftRelease] = [SwiftRelease.fallback]

    var newestSwift: String { swiftReleases.first?.version ?? SwiftRelease.fallback.version }

    func loadSwiftReleases() async {
        guard swiftReleases == [SwiftRelease.fallback] else { return }
        var request = URLRequest(url: SwiftRelease.releasesURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let releases = try? SwiftRelease.parse(data), !releases.isEmpty else { return }
        swiftReleases = releases
    }

    /// Saves an environment (new or changed). The agent builds its image in the background; the
    /// old image keeps serving until the new one is ready.
    func save(_ draft: EnvironmentDraft) {
        perform { [self] in
            guard let configuration = try await connection.configuration() else { throw AppError("Choose what to serve first.") }
            if let problem = draft.problem(existing: draft.isNew ? configuration.environments : [], budget: budget) {
                throw AppError(problem)
            }
            var draft = draft
            if draft.os == .macOS, let xcode = draft.xcode {
                let folder = paths.xcode
                draft.xcode = try await Task.detached { try XcodeArchive.adopt(xcode, into: folder) }.value
            }
            try await connection.setConfiguration(draft.apply(to: configuration))
        }
    }

    /// Lets Homerun build an image for an environment that uses one made elsewhere.
    func adoptRecipe(_ environment: String) {
        perform { [self] in
            guard var configuration = try await connection.configuration(),
                  let index = configuration.environments.firstIndex(where: { $0.name == environment }) else { return }
            configuration.environments[index].recipe = EnvironmentRecipe(swiftVersions: [newestSwift])
            try await connection.setConfiguration(configuration)
        }
    }

    func removeEnvironment(_ name: String) {
        perform { [self] in
            guard var configuration = try await connection.configuration() else { return }
            guard configuration.environments.first(where: { $0.name == name })?.isDefault == false else {
                throw AppError("The default environment cannot be removed.")
            }
            try? await connection.cancelImageBuild(environment: name)
            configuration.environments.removeAll { $0.name == name }
            try await connection.setConfiguration(configuration)
        }
    }

    func rebuild(_ environment: String) {
        perform { [self] in try await connection.buildImage(environment: environment) }
    }

    func cancelBuild(_ environment: String) {
        perform { [self] in try await connection.cancelImageBuild(environment: environment) }
    }

    // MARK: Build cache

    /// Changes one environment's cache settings. Applies to the next job; running jobs keep theirs.
    func setCache(_ environment: String, _ settings: CacheSettings) {
        perform { [self] in
            guard var configuration = try await connection.configuration(),
                  let index = configuration.environments.firstIndex(where: { $0.name == environment }) else { return }
            configuration.environments[index].cache = settings
            try await connection.setConfiguration(configuration)
        }
    }

    func clearCache(_ environment: String) {
        perform { [self] in try await connection.clearCache(environment: environment) }
    }

    /// Bytes the environment's cache takes on disk; nil when it has none yet.
    func cacheBytes(_ environment: String) -> UInt64? { status?.caches[environment] }

    /// Moves the caches to `folder` (nil: Application Support). The old caches are deleted.
    func setCacheDirectory(_ folder: URL?) {
        perform { [self] in
            if let folder {
                let type = try? folder.resourceValues(forKeys: [.volumeTypeNameKey]).volumeTypeName
                guard type?.lowercased() == "apfs" else {
                    throw AppError("\(folder.path) is not on an APFS volume. The cache needs APFS clones; format the volume as APFS or choose another folder.")
                }
            }
            guard var configuration = try await connection.configuration() else { throw AppError("Choose what to serve first.") }
            configuration.cacheDirectory = folder?.path
            try await connection.setConfiguration(configuration)
        }
    }

    // MARK: Power

    /// Lets this Mac take jobs on battery, or not. Applies at once; running jobs always finish.
    func setServesOnBattery(_ on: Bool) {
        perform { [self] in
            guard var configuration = try await connection.configuration() else { throw AppError("Choose what to serve first.") }
            configuration.servesOnBattery = on ? true : nil
            try await connection.setConfiguration(configuration)
        }
    }

    // MARK: Routing (M3.2, M3.7)

    /// Turns the routing variable and the heartbeat on or off. A running pool restarts after its
    /// running jobs finish, so the change applies.
    func setRouting(variable: Bool, heartbeat: Bool) {
        perform { [self] in
            guard var configuration = try await connection.configuration() else { throw AppError("Choose what to serve first.") }
            configuration.fallbackVariable = variable ? (configuration.fallbackVariable ?? FallbackVariable()) : nil
            configuration.heartbeatVariable = heartbeat ? (configuration.heartbeatVariable ?? HeartbeatVariable()) : nil
            try await connection.setConfiguration(configuration)
        }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func build(_ environment: String) -> ImageBuild? {
        status?.builds.first { $0.environment == environment }
    }

    // MARK: Logs

    func logs(runner: String?, lines: Int = 300) async -> String {
        do { return try await connection.logs(runner: runner, lines: lines) } catch { return "\(error)" }
    }
}

struct AppError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
