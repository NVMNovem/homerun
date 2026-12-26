import Foundation

/// Builds environment images in the background, one at a time: downloads on the Mac, waits until
/// running jobs leave room for the build VM, runs the generated setup script in a stock Ubuntu or
/// macOS VM, and hands the new image to the agent, which switches new jobs to it. Running jobs keep
/// the image they booted (each VM has its own APFS clone). A failed build changes nothing: the old
/// image keeps serving.
public actor ImageBuilder {
    public struct Paths: Sendable {
        /// Built images, `<environment>-<timestamp>.ext4` or `.macvm`, and the ``MacBaseImage``.
        public var images: URL
        /// Download cache, shared by builds.
        public var downloads: URL
        /// Per-build working directories (the `/provision` share, the VM directory).
        public var builds: URL
        /// Build logs, `build-<environment>.log`, read like runner logs.
        public var logs: URL
        public var kernel: URL
        public var initfs: URL
        public var store: URL
        /// Homerun's copies of Xcode archives (``XcodeArchive``).
        public var xcode: URL
        /// `homerun-guest`, copied into macOS images.
        public var guestAgent: URL

        public init(images: URL, downloads: URL, builds: URL, logs: URL, kernel: URL, initfs: URL, store: URL,
                    xcode: URL, guestAgent: URL) {
            self.xcode = xcode
            self.guestAgent = guestAgent
            self.images = images
            self.downloads = downloads
            self.builds = builds
            self.logs = logs
            self.kernel = kernel
            self.initfs = initfs
            self.store = store
        }
    }

    public struct Hooks: Sendable {
        /// Reserves memory (and for macOS a VM slot) for the build VM next to running jobs. False:
        /// not now, ask again later, or release to give up.
        public var reserve: @Sendable (UInt64, RunnerOS) async -> Bool
        public var release: @Sendable () async -> Void
        /// A build succeeded: switch the environment to `rootfs`. Returns the environments as now
        /// configured, so unused downloads can be removed.
        public var finished: @Sendable (_ environment: String, _ rootfs: String, _ built: BuiltImage) async throws -> [RunnerEnvironment]
        public var freeDiskBytes: @Sendable () -> UInt64

        public init(reserve: @escaping @Sendable (UInt64, RunnerOS) async -> Bool, release: @escaping @Sendable () async -> Void,
                    finished: @escaping @Sendable (String, String, BuiltImage) async throws -> [RunnerEnvironment],
                    freeDiskBytes: @escaping @Sendable () -> UInt64) {
            self.reserve = reserve
            self.release = release
            self.finished = finished
            self.freeDiskBytes = freeDiskBytes
        }
    }

    /// Memory and CPUs of the build VM.
    public static let buildMemory: UInt64 = 4 * .gibibyte
    public static let buildCPUs = 4
    /// The macOS build VM: Xcode's first launch and simulators need more than a Linux build.
    public static let macBuildMemory: UInt64 = 8 * .gibibyte
    /// A build needs room for downloads (a Swift toolchain is about 1 GB) and the image (about 4 GB
    /// per toolchain). macOS images: ``MacRecipe/minimumFreeDisk(hasBase:)``.
    public static let minimumFreeDisk: UInt64 = 25 * .gibibyte

    private let paths: Paths
    private let backend: any ImageBuildBackend
    private let hooks: Hooks
    private let sleep: RunnerPool.Sleep
    private let log: @Sendable (String) -> Void
    private let now: @Sendable () -> Date

    private var builds: [String: ImageBuild] = [:]
    /// Bumped by every ``build(_:)``: a cancelled run of an older one must not overwrite the status
    /// of the build that replaced it.
    private var generations: [String: Int] = [:]
    private var pending: [(environment: RunnerEnvironment, generation: Int)] = []
    private var current: (name: String, task: Task<Void, Never>, log: LockedBuildLog)?
    private var worker: Task<Void, Never>?
    private var kernel: Double?

    public init(paths: Paths, backend: any ImageBuildBackend, hooks: Hooks,
                sleep: @escaping RunnerPool.Sleep = { try await Task.sleep(for: $0) },
                log: @escaping @Sendable (String) -> Void = { _ in }, now: @escaping @Sendable () -> Date = { Date() }) {
        self.paths = paths
        self.backend = backend
        self.hooks = hooks
        self.sleep = sleep
        self.log = log
        self.now = now
    }

    // MARK: Asking

    /// Every build since the agent started, the running one with its live steps.
    public var status: [ImageBuild] {
        builds.values.map { build in
            guard let current, current.name == build.environment, !build.phase.isFinished else { return build }
            var live = build
            if build.phase == .building { live.steps = current.log.steps }
            return live
        }
        .sorted { $0.environment < $1.environment }
    }

    /// 0...1 while the kernel downloads, else nil.
    public var kernelProgress: Double? { kernel }

    public func isBuilding(_ environment: String) -> Bool {
        current?.name == environment || pending.contains { $0.environment.name == environment }
    }

    // MARK: Building

    /// Queues a build of `environment`'s recipe. A build of the same environment that is queued is
    /// replaced; one that is running is cancelled and started again with the new recipe.
    public func build(_ environment: RunnerEnvironment) {
        guard let recipe = environment.recipe else { return }
        pending.removeAll { $0.environment.name == environment.name }
        generations[environment.name, default: 0] += 1
        pending.append((environment, generations[environment.name]!))
        builds[environment.name] = ImageBuild(
            environment: environment.name, phase: .waitingForMemory, detail: "Queued",
            steps: ProvisionScript.stepNames(for: recipe).map { BuildStep($0) },
            changes: recipe.changes(from: environment.built?.recipe), startedAt: now())
        if current?.name == environment.name { current?.task.cancel() }
        startWorker()
    }

    /// Cancels a queued or running build. The old image keeps serving.
    public func cancel(_ environment: String) {
        if pending.contains(where: { $0.environment.name == environment }) {
            pending.removeAll { $0.environment.name == environment }
            generations[environment, default: 0] += 1
            builds[environment]?.phase = .cancelled
            builds[environment]?.detail = "Cancelled"
            builds[environment]?.finishedAt = now()
        }
        if current?.name == environment { current?.task.cancel() }
    }

    /// Puts the kernel in place now (the first run), reporting progress in ``kernelProgress``.
    public func installKernel() async throws {
        kernel = 0
        defer { kernel = nil }
        try await backend.ensureKernel { fraction in Task { await self.setKernel(fraction) } }
    }

    private func setKernel(_ fraction: Double) { if kernel != nil { kernel = fraction } }

    /// Waits until no build is queued or running (tests, and the agent stopping).
    public func waitUntilIdle() async {
        while let worker { await worker.value }
    }

    private func startWorker() {
        guard worker == nil else { return }
        worker = Task {
            while case let (next, generation)? = self.takeNext() {
                let buildLog = LockedBuildLog(expected: ProvisionScript.stepNames(for: next.recipe ?? EnvironmentRecipe()))
                let task = Task { await self.run(next, generation: generation, buildLog: buildLog) }
                self.setCurrent(next.name, task, buildLog)
                await task.value
                self.setCurrent(nil, nil, nil)
            }
            self.workerEnded()
        }
    }

    private func takeNext() -> (RunnerEnvironment, Int)? { pending.isEmpty ? nil : pending.removeFirst() }

    private func setCurrent(_ name: String?, _ task: Task<Void, Never>?, _ log: LockedBuildLog?) {
        if let name, let task, let log { current = (name, task, log) } else { current = nil }
    }

    private func workerEnded() {
        worker = nil
        if !pending.isEmpty { startWorker() }
    }

    private func update(_ name: String, _ phase: ImageBuild.Phase, _ detail: String?, progress: Double? = nil) {
        guard generations[name] == running[name] else { return }
        builds[name]?.phase = phase
        builds[name]?.detail = detail
        builds[name]?.progress = progress
    }

    private func setProgress(_ name: String, _ fraction: Double) {
        guard generations[name] == running[name] else { return }
        if builds[name]?.phase == .downloading || builds[name]?.phase == .installing { builds[name]?.progress = fraction }
    }

    private func finish(_ name: String, _ phase: ImageBuild.Phase, _ detail: String?, steps: [BuildStep]? = nil) {
        guard generations[name] == running[name] else { return }
        update(name, phase, detail)
        if let steps { builds[name]?.steps = steps }
        builds[name]?.finishedAt = now()
    }

    // MARK: One build

    /// The generation of the build that is running, per environment.
    private var running: [String: Int] = [:]

    private func run(_ environment: RunnerEnvironment, generation: Int, buildLog: LockedBuildLog) async {
        let name = environment.name
        running[name] = generation
        guard let recipe = environment.recipe else { return }
        if let problem = recipe.problem { return finish(name, .failed, problem) }
        let isMac = environment.os == .macOS
        if isMac, let problem = backend.macOSBuildProblem { return finish(name, .failed, problem) }
        let base = isMac ? self.base(for: recipe) : nil
        let free = hooks.freeDiskBytes()
        let needed = recipe.macOS?.minimumFreeDisk(hasBase: base != nil) ?? Self.minimumFreeDisk
        guard free >= needed else {
            return finish(name, .failed, "Only \(gigabytes(free)) free; a build needs \(gigabytes(needed)).")
        }

        let work = paths.builds.appendingPathComponent(name)
        // Built in the working directory and moved when it is complete: what is in `images` is
        // finished, and whatever no environment uses there may be deleted at any time.
        let fileExtension = isMac ? ImageRetention.macExtension : "ext4"
        var date = now()
        var image: URL
        repeat {   // two builds within a second
            image = paths.images.appendingPathComponent("\(name)-\(Self.stamp(date)).\(fileExtension)")
            date += 1
        } while FileManager.default.fileExists(atPath: image.path)
        let output = work.appendingPathComponent(image.lastPathComponent)
        let logURL = paths.logs.appendingPathComponent("\(ImageBuild.logName(name)).log")
        do {
            let fm = FileManager.default
            for dir in [paths.images, paths.downloads, paths.logs] {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            try? fm.removeItem(at: work)
            let share = work.appendingPathComponent("share")
            try fm.createDirectory(at: share, withIntermediateDirectories: true)
            _ = fm.createFile(atPath: logURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
            let logFile = try FileHandle(forWritingTo: logURL)
            defer { try? logFile.close() }

            // Downloads need no VM, so running jobs are not held up by them.
            if !isMac {
                update(name, .downloading, "Linux kernel", progress: 0)
                try await backend.ensureKernel { fraction in Task { await self.setProgress(name, fraction) } }
                update(name, .downloading, "Init filesystem")
                try await backend.ensureInitFilesystem()
            }
            update(name, .downloading, "Finding the newest GitHub runner")
            let runnerVersion: String
            if let pinned = recipe.runnerVersion { runnerVersion = pinned } else { runnerVersion = try await backend.latestRunnerVersion() }
            let downloads = ProvisionScript.downloads(for: recipe, runnerVersion: runnerVersion, arch: environment.arch)
            for item in downloads {
                try await download(item, for: name)
                // An APFS clone where possible: the share costs no extra disk.
                try fm.copyItem(at: paths.downloads.appendingPathComponent(item.fileName),
                                to: share.appendingPathComponent(item.fileName))
            }
            let restoreImage = isMac && base == nil ? try await downloadMacOS(for: recipe, name: name) : nil
            try writeShare(share, recipe: recipe, runnerVersion: runnerVersion, arch: environment.arch)

            // Memory: on a 16 GB Mac a job and a build do not fit together, so the build waits.
            let memory = isMac ? min(Self.macBuildMemory, max(environment.memoryBytes, 4 * .gibibyte)) : Self.buildMemory
            while !(await hooks.reserve(memory, environment.os)) {
                update(name, .waitingForMemory, "Waiting for running jobs to finish")
                try await sleep(.seconds(10))
            }
            try Task.checkCancellation()

            var macOS = base
            if let restoreImage { macOS = try await install(restoreImage, for: name, in: work, memory: memory, logFile: logFile) }
            try Task.checkCancellation()
            update(name, .building, "Building the image")
            log("building the \(name) image")
            let request = ProvisionRequest(
                name: "homerun-build-\(name)", os: environment.os, baseImage: macOS?.path ?? recipe.baseImage,
                shareDirectory: share.path, script: ProvisionScript.scriptName, output: output.path,
                vmDirectory: work.appendingPathComponent("vm").path, kernel: paths.kernel.path,
                initfs: paths.initfs.path, store: paths.store.path, cpus: Self.buildCPUs, memoryBytes: memory,
                arch: environment.arch)
            let code = try await backend.provision(request) { text in
                logFile.write(Data(text.utf8))
                buildLog.feed(text)
            }
            buildLog.finish(success: code == 0)
            try Task.checkCancellation()
            guard code == 0 else {
                let step = buildLog.steps.first { $0.state == .failed }?.name ?? "setup"
                log("the \(name) image build failed in \(step) (exit \(code))")
                try? fm.removeItem(at: work)
                await hooks.release()
                return finish(name, .failed, "“\(step)” failed (exit \(code)). The previous image keeps serving.", steps: buildLog.steps)
            }

            let built = BuiltImage(recipe: recipe, runnerVersion: runnerVersion, builtAt: now(),
                                   allocatedBytes: backend.allocatedBytes(of: output.path), macOSVersion: macOS?.version)
            try fm.moveItem(at: output, to: image)
            let environments: [RunnerEnvironment]
            do { environments = try await hooks.finished(name, image.path, built) } catch {
                try? fm.removeItem(at: image)
                throw error
            }
            removeUnusedDownloads(environments, justUsed: Set(downloads.map(\.fileName)))
            try? fm.removeItem(at: work)
            await hooks.release()
            log("the \(name) image is ready: \(image.lastPathComponent)")
            finish(name, .succeeded, "Ready. New jobs use it; running jobs finish on the old image.", steps: buildLog.steps)
        } catch {
            try? FileManager.default.removeItem(at: work)
            await hooks.release()
            if Task.isCancelled || error is CancellationError {
                finish(name, .cancelled, "Cancelled. The previous image keeps serving.")
            } else {
                buildLog.finish(success: false)
                log("the \(name) image build failed: \(error)")
                finish(name, .failed, "\(error). The previous image keeps serving.", steps: builds[name]?.phase == .building ? buildLog.steps : nil)
            }
        }
    }

    private func download(_ item: ProvisionDownload, for name: String) async throws {
        try Task.checkCancellation()
        update(name, .downloading, item.title, progress: 0)
        try await backend.download(item, into: paths.downloads) { fraction in Task { await self.setProgress(name, fraction) } }
    }

    /// The script and files the build VM mounts, next to the downloads.
    private func writeShare(_ share: URL, recipe: EnvironmentRecipe, runnerVersion: String, arch: RunnerArch) throws {
        let fm = FileManager.default
        let script: String
        if let mac = recipe.macOS {
            script = MacProvisionScript.render(recipe, runnerVersion: runnerVersion)
            try fm.copyItem(at: paths.guestAgent, to: share.appendingPathComponent(MacProvisionScript.guestAgentName))
            if let xcode = mac.xcode {
                guard fm.fileExists(atPath: xcode) else {
                    throw HomerunError.host("\(URL(fileURLWithPath: xcode).lastPathComponent) is gone; choose the Xcode archive again")
                }
                try fm.copyItem(at: URL(fileURLWithPath: xcode), to: share.appendingPathComponent(MacProvisionScript.xcodeName))
            }
        } else {
            script = ProvisionScript.render(recipe, runnerVersion: runnerVersion, arch: arch)
            try write(ProvisionScript.entrypoint, to: share.appendingPathComponent(ProvisionScript.entrypointName))
        }
        try write(script, to: share.appendingPathComponent(ProvisionScript.scriptName))
        if !recipe.script.isEmpty {
            try write(recipe.script, to: share.appendingPathComponent(ProvisionScript.customScriptName))
        }
    }

    // MARK: macOS

    private func bases() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: paths.images.path)) ?? []).map { paths.images.appendingPathComponent($0).path }
    }

    private func base(for recipe: EnvironmentRecipe) -> MacBaseImage? {
        MacBaseImage.best(of: bases(), minimum: recipe.macOS?.minimumMacOS)
    }

    /// Downloads the newest macOS (about 25 GB; an interrupted download continues next time).
    private func downloadMacOS(for recipe: EnvironmentRecipe, name: String) async throws -> MacRestoreImage {
        update(name, .downloading, "Finding the newest macOS")
        let latest = try await backend.latestMacOS()
        if let minimum = recipe.macOS?.minimumMacOS, !MacBaseImage.isVersion(latest.version, atLeast: minimum) {
            throw HomerunError.host("the newest macOS Apple offers for this Mac is \(latest.version), not \(minimum)")
        }
        guard MacBaseImage.isVersion(latest.version, atLeast: "\(MacRecipe.requiredHostVersion)") else {
            throw HomerunError.host("Apple offers macOS \(latest.version) for this Mac, and macOS images need \(MacRecipe.requiredHostVersion) or later")
        }
        try await download(ProvisionDownload(fileName: latest.fileName, url: latest.url,
                                             title: "macOS \(latest.version) (about 25 GB, once per macOS version)"), for: name)
        return latest
    }

    /// Installs the downloaded macOS into the base image that every later build clones, then
    /// deletes the download and older bases.
    private func install(_ restoreImage: MacRestoreImage, for name: String, in work: URL, memory: UInt64,
                         logFile: FileHandle) async throws -> MacBaseImage {
        let fm = FileManager.default
        update(name, .installing, "macOS \(restoreImage.version)", progress: 0)
        log("installing macOS \(restoreImage.version) (\(restoreImage.build))")
        let download = paths.downloads.appendingPathComponent(restoreImage.fileName)
        let folder = work.appendingPathComponent(restoreImage.baseName)
        let code = try await backend.installMacOS(MacInstallRequest(
            restoreImage: download.path, output: folder.path, cpus: Self.buildCPUs, memoryBytes: memory)) { text in
            logFile.write(Data(text.utf8))
            if let fraction = MacInstallRequest.progress(in: text) { Task { await self.setProgress(name, fraction) } }
        }
        try Task.checkCancellation()
        guard code == 0 else {
            // Perhaps a damaged download; the next try gets a new one.
            try? fm.removeItem(at: download)
            throw HomerunError.host("macOS \(restoreImage.version) could not be installed (exit \(code)); see the build log")
        }
        let older = bases().compactMap(MacBaseImage.init)
        let path = paths.images.appendingPathComponent(restoreImage.baseName)
        try? fm.removeItem(at: path)
        try fm.moveItem(at: folder, to: path)
        for base in older where base.path != path.path { try? fm.removeItem(atPath: base.path) }
        try? fm.removeItem(at: download)
        guard let base = MacBaseImage(path: path.path) else { throw HomerunError.host("unexpected macOS version \(restoreImage.version)") }
        return base
    }

    private func write(_ text: String, to url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o755]) else {
            throw HomerunError.host("cannot write \(url.path)")
        }
    }

    /// Keeps the files this build used and those a configured recipe will need again; a Swift
    /// toolchain download is about 1 GB.
    private func removeUnusedDownloads(_ environments: [RunnerEnvironment], justUsed: Set<String>) {
        var keep = justUsed
        let usesMacOS = environments.contains { $0.os == .macOS }
        for environment in environments {
            guard let recipe = environment.recipe else { continue }
            let runner = environment.built?.runnerVersion ?? recipe.runnerVersion ?? ""
            keep.formUnion(ProvisionScript.downloads(for: recipe, runnerVersion: runner, arch: environment.arch).map(\.fileName))
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: paths.downloads.path)) ?? []
        // A macOS download that was interrupted continues in the next build.
        for file in files where !keep.contains(file) && !(usesMacOS && file.contains(".ipsw")) {
            try? FileManager.default.removeItem(at: paths.downloads.appendingPathComponent(file))
        }
    }

    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}

/// A build's step list, fed from the output callback's thread and read by the builder.
final class LockedBuildLog: @unchecked Sendable {
    private let lock = NSLock()
    private var log: BuildLog

    init(expected: [String]) { log = BuildLog(expected: expected) }

    var steps: [BuildStep] { lock.withLock { log.steps } }
    func feed(_ text: String) { lock.withLock { log.feed(text) } }
    func finish(success: Bool) { lock.withLock { log.finish(success: success) } }
}
