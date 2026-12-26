import Foundation
import Testing
@testable import HomerunCore

/// Builds against a fake backend: downloads write small files, the build VM prints the steps the
/// script would and exits with the chosen code.
@Suite struct ImageBuilderTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-builder-\(UUID())")

    final class Backend: ImageBuildBackend, @unchecked Sendable {
        let lock = NSLock()
        var exitCode: Int32 = 0
        var failStep: String?
        var hang = false
        var requests: [ProvisionRequest] = []
        var downloaded: [String] = []
        var sharedFiles: [String] = []

        var latestRunner = "2.340.0"
        func setLatestRunner(_ version: String) { lock.withLock { latestRunner = version } }
        func latestRunnerVersion() async throws -> String { lock.withLock { latestRunner } }
        func download(_ item: ProvisionDownload, into directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
            lock.withLock { downloaded.append(item.fileName) }
            progress(1)
            try Data("x".utf8).write(to: directory.appendingPathComponent(item.fileName))
        }
        func ensureKernel(progress: @escaping @Sendable (Double) -> Void) async throws {}
        func ensureInitFilesystem() async throws {}
        func provision(_ request: ProvisionRequest, output: @escaping @Sendable (String) -> Void) async throws -> Int32 {
            let shared = (try? FileManager.default.contentsOfDirectory(atPath: request.shareDirectory)) ?? []
            let (code, fail, hangs) = lock.withLock { () -> (Int32, String?, Bool) in
                self.requests.append(request)
                self.sharedFiles = shared.sorted()
                return (self.exitCode, self.failStep, self.hang)
            }
            if hangs {
                while !Task.isCancelled && lock.withLock({ self.hang }) { try? await Task.sleep(for: .milliseconds(5)) }
                if Task.isCancelled { throw CancellationError() }
            }
            let script = try String(contentsOfFile: request.shareDirectory + "/setup.sh", encoding: .utf8)
            for line in script.split(separator: "\n") where line.hasPrefix("step ") {
                let name = line.dropFirst(5)
                output("== 10:00:00 \(name)\n")
                if String(name) == fail { output("E: something broke\n"); return code }
            }
            _ = FileManager.default.createFile(atPath: request.output, contents: Data("image".utf8))
            return code
        }
        var macProblem: String?
        var macOSBuildProblem: String? { lock.withLock { macProblem } }
        var latestMac = MacRestoreImage(version: "27.0.1", build: "26A100", url: URL(string: "https://updates.cdn-apple.com/mac.ipsw")!)
        func latestMacOS() async throws -> MacRestoreImage { lock.withLock { latestMac } }
        var installs: [MacInstallRequest] = []
        func installMacOS(_ request: MacInstallRequest, output: @escaping @Sendable (String) -> Void) async throws -> Int32 {
            lock.withLock { installs.append(request) }
            output(MacInstallRequest.progressLine(0.5) + "\n")
            try FileManager.default.createDirectory(atPath: request.output, withIntermediateDirectories: false)
            return 0
        }
        func allocatedBytes(of path: String) -> UInt64 { 4 * .gibibyte }
    }

    final class Calls: @unchecked Sendable {
        let lock = NSLock()
        var reserveAnswers: [Bool] = []
        var reserved = 0, released = 0
        var finished: [(String, String, BuiltImage)] = []
        func reserve() -> Bool { lock.withLock { reserved += 1; return reserveAnswers.isEmpty ? true : reserveAnswers.removeFirst() } }
    }

    func makeBuilder(_ backend: Backend, _ calls: Calls, freeDisk: UInt64 = 100 * .gibibyte) -> ImageBuilder {
        let paths = ImageBuilder.Paths(
            images: dir.appendingPathComponent("images"), downloads: dir.appendingPathComponent("downloads"),
            builds: dir.appendingPathComponent("builds"), logs: dir.appendingPathComponent("logs"),
            kernel: dir.appendingPathComponent("kernel/vmlinux"), initfs: dir.appendingPathComponent("initfs.ext4"),
            store: dir.appendingPathComponent("store"),
            xcode: dir.appendingPathComponent("xcode"), guestAgent: dir.appendingPathComponent("homerun-guest"))
        return ImageBuilder(paths: paths, backend: backend, hooks: .init(
            reserve: { _, _ in calls.reserve() },
            release: { calls.lock.withLock { calls.released += 1 } },
            finished: { name, rootfs, built in
                calls.lock.withLock { calls.finished.append((name, rootfs, built)) }
                return [RunnerEnvironment(name: name, rootfs: rootfs, recipe: built.recipe, built: built)]
            },
            freeDiskBytes: { freeDisk }),
            sleep: { _ in try await Task.sleep(for: .milliseconds(1)) })
    }

    let recipe = EnvironmentRecipe(swiftVersions: ["6.2.4"], aptPackages: ["jq"], script: "echo hi")
    var env: RunnerEnvironment { RunnerEnvironment(name: "default", rootfs: "", recipe: recipe) }

    @Test func aSuccessfulBuildHandsOverTheNewImage() async throws {
        let backend = Backend(), calls = Calls()
        let builder = makeBuilder(backend, calls)
        await builder.build(env)
        await builder.waitUntilIdle()

        let build = try #require(await builder.status.first)
        #expect(build.phase == .succeeded)
        #expect(build.steps.allSatisfy { $0.state == .done })
        let (name, rootfs, built) = try #require(calls.finished.first)
        #expect(name == "default")
        #expect(rootfs.hasPrefix(dir.appendingPathComponent("images/default-").path))
        #expect(FileManager.default.fileExists(atPath: rootfs))
        #expect(built.runnerVersion == "2.340.0")
        #expect(built.recipe == recipe)
        #expect(calls.released == 1)
        // The share held the downloads, the script, the entrypoint and the person's script.
        #expect(backend.sharedFiles.contains("setup.sh"))
        #expect(backend.sharedFiles.contains("entrypoint.sh"))
        #expect(backend.sharedFiles.contains("custom.sh"))
        #expect(backend.sharedFiles.contains("swift-6.2.4-RELEASE-ubuntu24.04-aarch64.tar.gz"))
        #expect(backend.requests.first?.memoryBytes == ImageBuilder.buildMemory)
        // The build directory is gone; the log stays, readable by the user only.
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("builds/default").path))
        let log = try String(contentsOf: dir.appendingPathComponent("logs/build-default.log"), encoding: .utf8)
        #expect(log.contains("== 10:00:00 Swift 6.2.4"))
    }

    @Test func anX64BuildUsesTheX64DownloadsAndAsksForRosetta() async throws {
        let backend = Backend(), calls = Calls()
        let builder = makeBuilder(backend, calls)
        await builder.build(RunnerEnvironment(name: "amd64", arch: .x64, rootfs: "", isDefault: false, recipe: recipe))
        await builder.waitUntilIdle()
        #expect(try #require(await builder.status.first).phase == .succeeded)
        #expect(backend.requests.first?.arch == .x64)
        #expect(backend.sharedFiles.contains("swift-6.2.4-RELEASE-ubuntu24.04.tar.gz"))
        #expect(backend.sharedFiles.contains("actions-runner-linux-x64-2.340.0.tar.gz"))
    }

    @Test func aFailedBuildNamesTheStepAndKeepsTheOldImage() async throws {
        let backend = Backend(), calls = Calls()
        backend.exitCode = 1
        backend.failStep = "Swift 6.2.4"
        let builder = makeBuilder(backend, calls)
        await builder.build(env)
        await builder.waitUntilIdle()

        let build = try #require(await builder.status.first)
        #expect(build.phase == .failed)
        #expect(build.failedStep?.name == "Swift 6.2.4")
        #expect(build.detail?.contains("previous image keeps serving") == true)
        #expect(calls.finished.isEmpty)
        #expect(calls.released == 1)
        let images = (try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("images").path)) ?? []
        #expect(images.isEmpty)
    }

    @Test func waitsUntilRunningJobsLeaveRoom() async throws {
        let backend = Backend(), calls = Calls()
        calls.reserveAnswers = [false, false, true]
        let builder = makeBuilder(backend, calls)
        await builder.build(env)
        await builder.waitUntilIdle()
        #expect(calls.reserved == 3)
        #expect(await builder.status.first?.phase == .succeeded)
    }

    @Test func tooLittleDiskFailsBeforeAnything() async throws {
        let backend = Backend(), calls = Calls()
        let builder = makeBuilder(backend, calls, freeDisk: 10 * .gibibyte)
        await builder.build(env)
        await builder.waitUntilIdle()
        #expect(await builder.status.first?.phase == .failed)
        #expect(backend.downloaded.isEmpty)
        #expect(calls.reserved == 0)
    }

    @Test func cancellingStopsTheBuildVM() async throws {
        let backend = Backend(), calls = Calls()
        backend.hang = true
        let builder = makeBuilder(backend, calls)
        await builder.build(env)
        #expect(await eventually { await builder.status.first?.phase == .building })
        await builder.cancel("default")
        await builder.waitUntilIdle()
        #expect(await builder.status.first?.phase == .cancelled)
        #expect(calls.finished.isEmpty)
        #expect(calls.released == 1)
    }

    @Test func aNewRecipeReplacesTheRunningBuild() async throws {
        let backend = Backend(), calls = Calls()
        backend.hang = true
        let builder = makeBuilder(backend, calls)
        await builder.build(env)
        #expect(await eventually { await builder.status.first?.phase == .building })
        backend.lock.withLock { backend.hang = false }
        var changed = env
        changed.recipe?.swiftVersions = ["6.3"]
        await builder.build(changed)
        await builder.waitUntilIdle()
        #expect(await builder.status.first?.phase == .succeeded)
        #expect(calls.finished.map { $0.2.recipe.swiftVersions } == [["6.3"]])
    }

    @Test func anEnvironmentWithoutARecipeIsNotBuilt() async {
        let builder = makeBuilder(Backend(), Calls())
        await builder.build(RunnerEnvironment(name: "imported", rootfs: "/a.ext4"))
        #expect(await builder.status.isEmpty)
    }

    // MARK: macOS

    func macEnv(_ recipe: MacRecipe = MacRecipe()) throws -> RunnerEnvironment {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("agent".utf8).write(to: dir.appendingPathComponent("homerun-guest"))
        return RunnerEnvironment(name: "macos", os: .macOS, rootfs: "", isDefault: false,
                                 recipe: EnvironmentRecipe(script: "echo hi", macOS: recipe))
    }

    func images() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("images").path)) ?? []).sorted()
    }

    @Test func theFirstMacBuildInstallsMacOSAndLaterOnesReuseIt() async throws {
        let backend = Backend(), calls = Calls()
        let builder = makeBuilder(backend, calls, freeDisk: 200 * .gibibyte)
        let xcode = dir.appendingPathComponent("Xcode_26.2.xip")
        let environment = try macEnv(MacRecipe(xcode: xcode.path))
        try Data("xip".utf8).write(to: xcode)
        await builder.build(environment)
        await builder.waitUntilIdle()

        #expect(await builder.status.first?.phase == .succeeded)
        #expect(backend.installs.count == 1)
        #expect(backend.downloaded == ["actions-runner-osx-arm64-2.340.0.tar.gz", "macos-27.0.1-26A100.ipsw"])
        #expect(backend.sharedFiles == ["Xcode.xip", "actions-runner-osx-arm64-2.340.0.tar.gz", "custom.sh", "homerun-guest", "setup.sh"])
        let request = try #require(backend.requests.first)
        #expect(request.os == .macOS)
        #expect(request.baseImage.hasSuffix("images/macos-27.0.1-26A100.macbase"))
        #expect(images().contains("macos-27.0.1-26A100.macbase"))
        #expect(calls.finished.first?.1.hasSuffix(".macvm") == true)
        #expect(calls.finished.first?.2.macOSVersion == "27.0.1")
        // The 25 GB download is gone once it is installed.
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("downloads/macos-27.0.1-26A100.ipsw").path))

        await builder.build(environment)
        await builder.waitUntilIdle()
        #expect(backend.installs.count == 1)
        #expect(backend.requests.count == 2)
    }

    @Test func aNewerMinimumReplacesTheInstalledMacOS() async throws {
        let backend = Backend(), calls = Calls()
        let builder = makeBuilder(backend, calls)
        let old = dir.appendingPathComponent("images/macos-27.0-26A1.macbase")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        await builder.build(try macEnv(MacRecipe(minimumMacOS: "27.0.1")))
        await builder.waitUntilIdle()
        #expect(await builder.status.first?.phase == .succeeded)
        #expect(images().filter { $0.hasSuffix(".macbase") } == ["macos-27.0.1-26A100.macbase"])

        await builder.build(try macEnv(MacRecipe(minimumMacOS: "28")))
        await builder.waitUntilIdle()
        #expect(await builder.status.first?.detail?.contains("the newest macOS Apple offers for this Mac is 27.0.1") == true)
    }

    @Test func aMacThatCannotBuildSaysSoBeforeDownloading() async throws {
        let backend = Backend(), calls = Calls()
        backend.macProblem = MacRecipe.hostProblem(macOSMajorVersion: 26)
        let builder = makeBuilder(backend, calls)
        await builder.build(try macEnv())
        await builder.waitUntilIdle()
        #expect(await builder.status.first?.detail?.contains("needs macOS 27") == true)
        #expect(backend.downloaded.isEmpty)

        backend.macProblem = nil
        let small = makeBuilder(backend, calls, freeDisk: 60 * .gibibyte)
        await small.build(try macEnv())
        await small.waitUntilIdle()
        #expect(await small.status.first?.detail == "Only 60 GB free; a build needs 85 GB.")
    }
}
