import ArgumentParser
import Foundation
import HomerunCore
import Testing
@testable import HomerunCLI

/// One serialized suite: commands read the process-wide `CLIEnvironment.current`.
@Suite(.serialized) struct HomerunCommandTests {
    let agent = FakeAgent(), service = FakeService(), output = BufferOutput()

    func run(_ args: [String], secret: String? = nil, files: Set<String> = ["/img/default.ext4"]) async throws {
        CLIEnvironment.current = CLIEnvironment(connection: agent, service: service, output: output,
                                                secrets: FixedSecret(value: secret), fileExists: { files.contains($0) })
        var command = try HomerunCommand.parseAsRoot(args)
        if var async = command as? AsyncParsableCommand { try await async.run() } else { try command.run() }
    }

    // MARK: Parsing

    @Test func setupNeedsExactlyOneScope() {
        #expect(throws: (any Error).self) { try HomerunCommand.parseAsRoot(["setup", "--image", "/i"]) }
        #expect(throws: (any Error).self) { try HomerunCommand.parseAsRoot(["setup", "--repo", "a/b", "--image", "/i", "--swift", "6.3"]) }
        #expect(throws: (any Error).self) { try HomerunCommand.parseAsRoot(["setup", "--repo", "a/b", "--swift", "5.9"]) }
        #expect((try? HomerunCommand.parseAsRoot(["setup", "--org", "o", "--runner-group", "3"])) != nil)
        #expect(throws: (any Error).self) { try HomerunCommand.parseAsRoot(["setup", "--org", "o", "--image", "/i"]) }
        #expect(throws: (any Error).self) {
            try HomerunCommand.parseAsRoot(["setup", "--org", "o", "--runner-group", "3", "--repo", "a/b", "--image", "/i"])
        }
        #expect(throws: (any Error).self) { try HomerunCommand.parseAsRoot(["setup", "--repo", "noslash", "--image", "/i"]) }
        #expect(throws: (any Error).self) { try HomerunCommand.parseAsRoot(["setup", "--repo", "a/b", "--image", "/i", "--cpus", "0"]) }
        #expect((try? HomerunCommand.parseAsRoot(["setup", "--repo", "a/b", "--repo", "a/c", "--image", "/i"])) != nil)
    }

    @Test func signInRefusesAnAddressWithoutTLS() {
        #expect(throws: (any Error).self) { try HomerunCommand.parseAsRoot(["sign-in", "--service", "http://homerun.example.com"]) }
        #expect((try? HomerunCommand.parseAsRoot(["sign-in", "--service", "http://localhost:8080"])) != nil)
    }

    @Test func theTokenIsNeverACommandLineArgument() {
        #expect(throws: (any Error).self) { try HomerunCommand.parseAsRoot(["token", "set", "github_pat_X"]) }
        #expect(throws: (any Error).self) { try HomerunCommand.parseAsRoot(["token", "set", "--token", "github_pat_X"]) }
    }

    @Test func everyCommandParses() throws {
        for args in [["status"], ["status", "--json"], ["start"], ["stop"], ["stop", "--now"], ["doctor"],
                     ["logs"], ["logs", "homerun-a-1", "-n", "20"], ["environments"], ["environments", "add-macos"], ["token", "set"],
                     ["sign-in"], ["sign-in", "--service", "https://homerun.example.com"], ["sign-out"], ["agent", "reset"],
                     ["environments", "add", "server", "--swift", "6.2.4", "--package", "jq"], ["environments", "build", "default"],
                     ["environments", "change", "default", "--memory-gb", "6"], ["mcp"]] {
            _ = try HomerunCommand.parseAsRoot(args)
        }
    }

    // MARK: Running

    @Test func setupForRepositoriesStoresTheConfigurationAndRegistersTheAgent() async throws {
        await agent.setFacts(SystemFacts(memoryBytes: 16 * .gibibyte, credential: .none))
        try await run(["setup", "--repo", "vdk/app", "--image", "/img/default.ext4", "--label", "gpu"])
        let stored = try #require(await agent.stored)
        #expect(stored.scope == .repositories(["vdk/app"]))
        #expect(stored.environments.first?.memoryBytes == 8 * .gibibyte)
        #expect(stored.extraLabels == ["gpu"])
        #expect(service.registrations == 1)
        #expect(await agent.started == 0)   // no token yet
        #expect(output.text.contains("homerun token set"))
        #expect(output.text.contains("homerun sign-in"))
    }

    @Test func setupWithoutAnImageLetsHomerunBuildOne() async throws {
        await agent.setFacts(SystemFacts(memoryBytes: 16 * .gibibyte, credential: .service))
        try await run(["setup", "--org", "NVMNovem", "--runner-group", "3", "--swift", "6.2.4", "--swift", "6.3"])
        let stored = try #require(await agent.stored)
        #expect(stored.environments.first?.recipe?.swiftVersions == ["6.2.4", "6.3"])
        #expect(stored.environments.first?.hasImage == false)
        #expect(output.text.contains("homerun environments"))
    }

    @Test func signInUsesNovemsSharedServiceByDefaultAndShowsTheCode() async throws {
        try await run(["sign-in"])
        #expect(await agent.signInServices == [URL(string: "https://homerun.novem.international")!])
        #expect(output.text.contains("https://github.com/login/device"))
        #expect(output.text.contains("ABCD-1234"))
        #expect(output.text.contains("as vdkdamian"))
        #expect(output.text.contains("homerun setup"))
        #expect(service.registrations == 1)
        #expect(await agent.started == 0)   // nothing set up to serve yet
    }

    @Test func signInToYourOwnServiceStartsServingWhenSetUp() async throws {
        await agent.setStored(PoolConfiguration(scope: .repositories(["vdk/app"]), environments: []))
        try await run(["sign-in", "--service", "https://homerun.example.com"])
        #expect(await agent.signInServices == [URL(string: "https://homerun.example.com")!])
        #expect(await agent.started == 1)
    }

    @Test func aFailedSignInSaysWhy() async throws {
        await agent.setSignInError("The sign-in code expired.")
        await #expect(throws: (any Error).self) { try await run(["sign-in"]) }
        #expect(output.errors.joined().contains("expired"))
    }

    @Test func aFreshlyRegisteredAgentIsWaitedFor() async throws {
        await agent.setStartingCalls(3)
        CLIEnvironment.current = CLIEnvironment(connection: agent, service: service, output: output)
        try await ensureAgent(.current, attempts: 5, pause: .milliseconds(1))
        #expect(service.registrations == 1)
        #expect(await agent.startingCalls == 0)
    }

    @Test func anAgentThatNeverStartsIsReported() async throws {
        await agent.setReachable(false)
        CLIEnvironment.current = CLIEnvironment(connection: agent, service: service, output: output)
        await #expect(throws: (any Error).self) { try await ensureAgent(.current, attempts: 3, pause: .milliseconds(1)) }
        #expect(output.errors.joined().contains("did not start"))
    }

    @Test func agentResetRegistersFromThisAppAndChecksTheBuild() async throws {
        service.isRegistered = true
        await agent.setFacts(SystemFacts(agentBuild: "Homerun 0.0.3 (build 31)", agentBundle: "/Apps/Homerun.app"))
        let client = AgentClient(build: "Homerun 0.0.3 (build 31)", bundle: "/Apps/Homerun.app")
        CLIEnvironment.current = CLIEnvironment(connection: agent, service: service, output: output, client: client)
        try await AgentReset.reset(.current, attempts: 3, pause: .milliseconds(1))
        #expect(service.registrations == 1)
        #expect(output.text.contains("runs from this app"))
    }

    @Test func agentResetReportsAnAgentStillRunFromAnotherApp() async throws {
        await agent.setFacts(SystemFacts(agentBuild: nil, agentBundle: nil))
        let client = AgentClient(build: "Homerun 0.0.3 (build 31)", bundle: "/Apps/Homerun.app")
        CLIEnvironment.current = CLIEnvironment(connection: agent, service: service, output: output, client: client)
        await #expect(throws: (any Error).self) { try await AgentReset.reset(.current, attempts: 2, pause: .milliseconds(1)) }
        #expect(output.errors.joined().contains("an older Homerun"))
    }

    @Test func agentResetOpensLoginItemsWhenMacOSDoesNotStartTheAgent() async throws {
        await agent.setReachable(false)
        CLIEnvironment.current = CLIEnvironment(connection: agent, service: service, output: output)
        await #expect(throws: (any Error).self) { try await AgentReset.reset(.current, attempts: 2, pause: .milliseconds(1)) }
        #expect(service.loginItemsOpened == 1)
        #expect(output.errors.joined().contains("off and on again"))
    }

    @Test func signOut() async throws {
        try await run(["sign-out"])
        #expect(await agent.signOuts == 1)
        #expect(output.text.contains("Signed out"))
    }

    @Test func setupForAnOrganisationStartsWhenATokenExists() async throws {
        await agent.setFacts(SystemFacts(memoryBytes: 32 * .gibibyte, credential: .token))
        try await run(["setup", "--org", "NVMNovem", "--runner-group", "3", "--image", "/img/default.ext4", "--routing-variable"])
        let stored = try #require(await agent.stored)
        #expect(stored.scope == .organization(name: "NVMNovem", runnerGroupID: 3))
        #expect(stored.fallbackVariable == FallbackVariable())
        #expect(stored.heartbeatVariable == nil)
        #expect(await agent.started == 1)
    }

    @Test func checkWorkflowFailsOnAServicesJobForHomerun() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("wf-\(UUID()).yml")
        defer { try? FileManager.default.removeItem(at: file) }
        try "jobs:\n  test:\n    runs-on: [self-hosted, homerun]\n    services:\n      db:\n        image: postgres\n"
            .write(to: file, atomically: true, encoding: .utf8)
        await #expect(throws: ExitCode.failure) { try await run(["check-workflow", file.path]) }
        #expect(output.text.contains("test runs on Homerun but uses services:"))
        try "jobs:\n  test:\n    runs-on: [self-hosted, homerun]\n".write(to: file, atomically: true, encoding: .utf8)
        try await run(["check-workflow", file.path])
        #expect(output.text.contains("No job that runs on Homerun needs Docker."))
    }

    @Test func setupWithHeartbeatTurnsItOnAndRouteShowsTheAction() async throws {
        await agent.setFacts(SystemFacts(memoryBytes: 32 * .gibibyte, credential: .token))
        try await run(["setup", "--repo", "vdk/app", "--image", "/img/default.ext4", "--heartbeat"])
        #expect(try #require(await agent.stored).heartbeatVariable == HeartbeatVariable())
        try await run(["route", "--os", "macos"])
        #expect(output.text.contains("uses: NVMNovem/homerun-route@1"))
        #expect(output.text.contains("heartbeat: ${{ vars.HOMERUN_HEARTBEAT }}"))
        #expect(output.text.contains("os: macos"))
        #expect(output.text.contains("--routing-variable"))
        #expect(throws: (any Error).self) { try HomerunCommand.parseAsRoot(["route", "--os", "windows"]) }
    }

    @Test func batteryShowsAndChangesOnlyThatSetting() async throws {
        await #expect(throws: ExitCode.failure) { try await run(["battery", "on"]) }
        #expect(output.errors.joined().contains("homerun setup"))
        var stored = PoolConfiguration(scope: .repositories(["vdk/app"]), environments: [], extraLabels: ["x"])
        await agent.setStored(stored)
        try await run(["battery"])
        #expect(output.text.contains("only when it is plugged in"))
        try await run(["battery", "on"])
        #expect(output.text.contains("on battery, down to 20%"))
        stored.servesOnBattery = true
        #expect(await agent.stored == stored)
        try await run(["battery", "off"])
        #expect(await agent.stored?.servesOnBattery == nil)
        #expect(throws: (any Error).self) { try HomerunCommand.parseAsRoot(["battery", "maybe"]) }
    }

    @Test func setupRefusesAMissingImageOrAVMThatDoesNotFit() async {
        await #expect(throws: ExitCode.failure) { try await run(["setup", "--repo", "a/b", "--image", "/nope.ext4"]) }
        await agent.setFacts(SystemFacts(memoryBytes: 16 * .gibibyte))
        await #expect(throws: ExitCode.failure) {
            try await run(["setup", "--repo", "a/b", "--image", "/img/default.ext4", "--memory-gb", "12"])
        }
        #expect(await agent.stored == nil)
    }

    @Test func tokenSetHandsTheTokenToTheAgentOnly() async throws {
        try await run(["token", "set"], secret: " github_pat_ABC123 \n")
        #expect(await agent.tokens == ["github_pat_ABC123"])
        #expect(!output.text.contains("ABC123"))
        await #expect(throws: ExitCode.failure) { try await run(["token", "set"], secret: "hunter2") }
        await #expect(throws: ExitCode.failure) { try await run(["token", "set"], secret: nil) }
    }

    @Test func statusRendersRunnersProblemsAndWarnings() async throws {
        let started = Date().addingTimeInterval(-300)
        await agent.setStatus(RunnerPoolStatus(
            serving: true,
            runners: [RunnerSnapshot(name: "homerun-a-1", environment: "default", target: "vdk/app", state: .busy,
                                     memoryBytes: 8 * .gibibyte, startedAt: started, job: "build",
                                     details: JobDetails(repository: "vdk/app", workflow: "CI", branch: "main",
                                                         runURL: URL(string: "https://github.com/vdk/app/actions/runs/7")))],
            budgetBytes: 10 * .gibibyte, usedBytes: 8 * .gibibyte, problem: nil,
            warnings: ["The GitHub token expires in 3 days."],
            recentJobs: [FinishedJob(runner: "homerun-a-0", environment: "default", job: "test",
                                     details: JobDetails(repository: "vdk/lib", workflow: "Tests", branch: "dev", pullRequest: 4),
                                     result: "Failed", finishedAt: started)]))
        try await run(["status"])
        #expect(output.lines.first == "Serving. 1 of 1 runner(s) busy.")
        #expect(output.text.contains("Memory: 8 GB of 10 GB"))
        #expect(output.text.contains("Warning: The GitHub token expires in 3 days."))
        #expect(output.text.contains("homerun-a-1  busy  default  vdk/app  5 min  job \"build\""))
        #expect(output.text.contains("    vdk/app · CI · main"))
        #expect(output.text.contains("    https://github.com/vdk/app/actions/runs/7"))
        #expect(output.text.contains("  Failed  \"test\"  vdk/lib · Tests · PR #4 (dev)"))
    }

    @Test func statusJSONDecodes() async throws {
        await agent.setStatus(RunnerPoolStatus(serving: true, budgetBytes: 1))
        try await run(["status", "--json"])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(RunnerPoolStatus.self, from: Data(output.text.utf8))
        #expect(decoded.serving && decoded.budgetBytes == 1)
    }

    @Test func anUnreachableAgentPointsAtDoctor() async {
        await agent.setReachable(false)
        await #expect(throws: ExitCode.failure) { try await run(["status"]) }
        #expect(output.errors.first?.contains("homerun doctor") == true)
    }

    @Test func doctorFailsWhenAnythingFails() async throws {
        await agent.setFacts(SystemFacts(credential: .token))
        try await run(["doctor"])
        #expect(output.lines.allSatisfy { $0.hasPrefix("ok") })
        await agent.setFacts(SystemFacts(freeDiskBytes: 1 * .gibibyte, credential: .token))
        await #expect(throws: ExitCode.failure) { try await run(["doctor"]) }
        #expect(output.text.contains("FAIL  Disk"))
    }

    @Test func stopDrainsUnlessNow() async throws {
        try await run(["stop"])
        try await run(["stop", "--now"])
        #expect(await agent.stops == [true, false])
    }

    @Test func environmentsAreListed() async throws {
        await agent.setFacts(SystemFacts(environments: ["default": false]))
        try await run(["setup", "--repo", "a/b", "--image", "/img/default.ext4"])
        try await run(["environments"])
        #expect(output.text.contains("default (default)  Linux ARM64  4 CPUs, 8 GB  label homerun-default  (image missing)"))
    }
}

extension HomerunCommandTests {
    @Test func doctorUsesLocalFactsWhenTheAgentIsDown() async {
        await agent.setReachable(false)
        CLIEnvironment.current = CLIEnvironment(connection: agent, service: service, output: output,
                                                localFacts: { SystemFacts(kernelPresent: false) })
        var command = try! HomerunCommand.parseAsRoot(["doctor"]) as! AsyncParsableCommand
        await #expect(throws: ExitCode.failure) { try await command.run() }
        #expect(output.text.contains("FAIL  Agent"))
        #expect(output.text.contains("FAIL  Kernel"))
    }

    @Test func addsAMacEnvironmentNextToTheDefault() async throws {
        let base = PoolConfiguration(scope: .repositories(["vdk/app"]), environments: [RunnerEnvironment(name: "default", rootfs: "/i")])
        await agent.setStored(base)
        await agent.setFacts(SystemFacts(macOSMajorVersion: 26))
        await #expect(throws: (any Error).self) { try await run(["environments", "add-macos"]) }
        await agent.setFacts(SystemFacts(macOSMajorVersion: 27))
        await #expect(throws: (any Error).self) { try await run(["environments", "add-macos", "--simulator", "iOS"]) }
        await #expect(throws: (any Error).self) { try await run(["environments", "add-macos", "--xcode", "/nowhere/Xcode_26.2.xip"]) }
        #expect(await agent.stored == base)

        try await run(["environments", "add-macos", "--brew", "swiftlint", "--memory-gb", "8"])
        let added = try #require(await agent.stored?.environments.last)
        #expect(added.name == "macos" && added.os == .macOS && !added.isDefault)
        #expect(added.recipe?.macOS == MacRecipe(homebrewPackages: ["swiftlint"]))
        #expect(output.text.contains("runs-on: [self-hosted, homerun-macos]"))
        await #expect(throws: (any Error).self) { try await run(["environments", "add-macos"]) }
    }

    @Test func environmentsAreAddedChangedAndRebuilt() async throws {
        let recipe = EnvironmentRecipe(swiftVersions: ["6.2.4"], aptPackages: ["jq"], script: "echo hi")
        let standard = RunnerEnvironment(name: "default", rootfs: "/img/default.ext4", recipe: recipe)
        await agent.setStored(PoolConfiguration(scope: .repositories(["vdk/app"]), environments: [standard]))
        await agent.setFacts(SystemFacts(memoryBytes: 32 * .gibibyte))

        try await run(["environments", "add", "server", "--swift", "6.3", "--package", "postgresql", "--memory-gb", "6"])
        let added = try #require(await agent.stored?.environments.last)
        #expect(added.name == "server" && !added.isDefault && added.memoryBytes == 6 * .gibibyte)
        #expect(added.recipe == EnvironmentRecipe(swiftVersions: ["6.3"], aptPackages: ["postgresql"]))
        #expect(output.text.contains("runs-on: [self-hosted, homerun-server]"))
        await #expect(throws: ExitCode.failure) { try await run(["environments", "add", "server"]) }
        await #expect(throws: ExitCode.failure) { try await run(["environments", "add", "db", "--package", "docker.io"]) }

        // Only what is given changes.
        try await run(["environments", "change", "default", "--swift", "6.2.4", "--swift", "6.3"])
        let changed = try #require(await agent.stored?.environments.first)
        #expect(changed.recipe == EnvironmentRecipe(swiftVersions: ["6.2.4", "6.3"], aptPackages: ["jq"], script: "echo hi"))
        #expect(changed.rootfs == "/img/default.ext4" && changed.isDefault)
        #expect(output.text.contains("Adds Swift 6.3"))
        try await run(["environments", "change", "default", "--cpus", "2"])
        #expect(output.text.contains("The image stays as it is."))
        await #expect(throws: ExitCode.failure) { try await run(["environments", "change", "nope", "--cpus", "2"]) }
        #expect(throws: (any Error).self) { try HomerunCommand.parseAsRoot(["environments", "change", "default"]) }

        try await run(["environments", "build", "default"])
        #expect(await agent.builds == ["default"])
    }

    @Test func checkWorkflowKnowsThisMacsLabelsAndFailsOnlyOnErrors() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("wf-\(UUID().uuidString).yml")
        defer { try? FileManager.default.removeItem(at: file) }
        try "jobs:\n  test:\n    runs-on: [self-hosted, homerun-gpu]\n".write(to: file, atomically: true, encoding: .utf8)
        await agent.setStored(PoolConfiguration(scope: .repositories(["vdk/app"]), environments: [RunnerEnvironment(name: "default", rootfs: "/i")]))
        try await run(["check-workflow", file.path])
        #expect(output.text.contains("warning: test asks for [self-hosted, homerun-gpu]"))
        await agent.setRepositoryChoices([RepositoryChoice(fullName: "vdk/site", isPrivate: false)])
        await #expect(throws: ExitCode.failure) { try await run(["check-workflow", file.path, "--repo", "vdk/site"]) }
        #expect(output.text.contains("error: The repository is public."))
    }
}
