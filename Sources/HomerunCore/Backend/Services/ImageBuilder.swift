import Foundation

/// Builds environment images in the background, one at a time: waits until running jobs leave
/// room for the build VM, downloads on the Mac, runs the generated setup script in a stock Ubuntu
/// VM, and hands the new golden ext4 to the agent, which switches new jobs to it. Running jobs keep
/// the image they booted (each VM has its own APFS clone). A failed build changes nothing: the old
/// image keeps serving.
public actor ImageBuilder {
    public struct Paths: Sendable {
        /// Built golden images, `<environment>-<timestamp>.ext4`.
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

        public init(images: URL, downloads: URL, builds: URL, logs: URL, kernel: URL, initfs: URL, store: URL) {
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
    /// A build needs room for downloads (a Swift toolchain is about 1 GB) and the image (about 4 GB
    /// per toolchain).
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
        if builds[name]?.phase == .downloading { builds[name]?.progress = fraction }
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
        let free = hooks.freeDiskBytes()
        guard free >= Self.minimumFreeDisk else {
            return finish(name, .failed, "Only \(gigabytes(free)) free; a build needs \(gigabytes(Self.minimumFreeDisk)).")
        }

        // Memory: on a 16 GB Mac a job and a build do not fit together, so the build waits.
        var reserved = false
        while !Task.isCancelled {
            if await hooks.reserve(Self.buildMemory, environment.os) { reserved = true; break }
            update(name, .waitingForMemory, "Waiting for running jobs to finish")
            do { try await sleep(.seconds(10)) } catch { break }
        }
        guard reserved else {
            await hooks.release()
            return finish(name, .cancelled, "Cancelled")
        }

        let work = paths.builds.appendingPathComponent(name)
        let output = paths.images.appendingPathComponent("\(name)-\(Self.stamp(now())).ext4")
        let logURL = paths.logs.appendingPathComponent("\(ImageBuild.logName(name)).log")
        var keepOutput = false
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

            update(name, .downloading, "Linux kernel", progress: 0)
            try await backend.ensureKernel { fraction in Task { await self.setProgress(name, fraction) } }
            update(name, .downloading, "Init filesystem")
            try await backend.ensureInitFilesystem()
            update(name, .downloading, "Finding the newest GitHub runner")
            let runnerVersion: String
            if let pinned = recipe.runnerVersion { runnerVersion = pinned } else { runnerVersion = try await backend.latestRunnerVersion() }
            let downloads = ProvisionScript.downloads(for: recipe, runnerVersion: runnerVersion, arch: environment.arch)
            for item in downloads {
                try Task.checkCancellation()
                update(name, .downloading, item.title, progress: 0)
                try await backend.download(item, into: paths.downloads) { fraction in Task { await self.setProgress(name, fraction) } }
                // An APFS clone where possible: the share costs no extra disk.
                try fm.copyItem(at: paths.downloads.appendingPathComponent(item.fileName),
                                to: share.appendingPathComponent(item.fileName))
            }
            try write(ProvisionScript.render(recipe, runnerVersion: runnerVersion, arch: environment.arch), to: share.appendingPathComponent(ProvisionScript.scriptName))
            try write(ProvisionScript.entrypoint, to: share.appendingPathComponent(ProvisionScript.entrypointName))
            if !recipe.script.isEmpty {
                try write(recipe.script, to: share.appendingPathComponent(ProvisionScript.customScriptName))
            }

            try Task.checkCancellation()
            update(name, .building, "Building the image")
            log("building the \(name) image")
            let request = ProvisionRequest(
                name: "homerun-build-\(name)", baseImage: recipe.baseImage, shareDirectory: share.path,
                script: ProvisionScript.scriptName, output: output.path,
                vmDirectory: work.appendingPathComponent("vm").path, kernel: paths.kernel.path,
                initfs: paths.initfs.path, store: paths.store.path, cpus: Self.buildCPUs, memoryBytes: Self.buildMemory,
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
                await hooks.release()
                return finish(name, .failed, "“\(step)” failed (exit \(code)). The previous image keeps serving.", steps: buildLog.steps)
            }

            let built = BuiltImage(recipe: recipe, runnerVersion: runnerVersion, builtAt: now(),
                                   allocatedBytes: backend.allocatedBytes(of: output.path))
            let environments = try await hooks.finished(name, output.path, built)
            keepOutput = true
            removeUnusedDownloads(environments, justUsed: Set(downloads.map(\.fileName)))
            try? fm.removeItem(at: work)
            await hooks.release()
            log("the \(name) image is ready: \(output.lastPathComponent)")
            finish(name, .succeeded, "Ready. New jobs use it; running jobs finish on the old image.", steps: buildLog.steps)
        } catch {
            if !keepOutput { try? FileManager.default.removeItem(at: output) }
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

    private func write(_ text: String, to url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o755]) else {
            throw HomerunError.host("cannot write \(url.path)")
        }
    }

    /// Keeps the files this build used and those a configured recipe will need again; a Swift
    /// toolchain download is about 1 GB.
    private func removeUnusedDownloads(_ environments: [RunnerEnvironment], justUsed: Set<String>) {
        var keep = justUsed
        for environment in environments {
            guard let recipe = environment.recipe else { continue }
            let runner = environment.built?.runnerVersion ?? recipe.runnerVersion ?? ""
            keep.formUnion(ProvisionScript.downloads(for: recipe, runnerVersion: runner, arch: environment.arch).map(\.fileName))
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: paths.downloads.path)) ?? []
        for file in files where !keep.contains(file) {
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
