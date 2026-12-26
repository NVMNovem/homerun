import Foundation

/// ``VirtualMachineHost`` that runs each VM in its own `homerun-vm` helper process, so a crashing
/// VM takes down only its own job, never the agent or another job.
///
/// The JIT config goes to the helper over its stdin: never on a command line, never on disk.
/// Foundation only, so it is tested on Linux with a stand-in helper script.
public struct HelperProcessHost: VirtualMachineHost {
    public struct Paths: Sendable {
        public var helper: URL
        public var kernel: URL
        public var initfs: URL
        /// Per-VM directories live here; anything in it at agent start is a leftover.
        public var vms: URL
        /// One log file per runner, the runner's console output.
        public var logs: URL

        public init(helper: URL, kernel: URL, initfs: URL, vms: URL, logs: URL) {
            self.helper = helper
            self.kernel = kernel
            self.initfs = initfs
            self.vms = vms
            self.logs = logs
        }
    }

    public let paths: Paths
    /// How long `stop()` waits after SIGTERM before SIGKILL.
    public var stopGrace: Duration
    /// Build caches. Nil: VMs get none.
    public var caches: CacheStore?
    /// The cache folder the person chose (``PoolConfiguration/cacheDirectory``), read at every
    /// VM start so a change applies to the next job.
    public var cacheDirectory: @Sendable () -> String?

    public init(paths: Paths, stopGrace: Duration = .seconds(15), caches: CacheStore? = nil,
                cacheDirectory: @escaping @Sendable () -> String? = { nil }) {
        self.paths = paths
        self.stopGrace = stopGrace
        self.caches = caches
        self.cacheDirectory = cacheDirectory
    }

    public func prepare(_ environment: RunnerEnvironment) async throws {
        let fm = FileManager.default
        var needed = [("the VM helper", paths.helper.path), ("the \(environment.name) image", environment.rootfs)]
        if environment.os == .linux {
            needed += [("the Linux kernel", paths.kernel.path), ("the init filesystem", paths.initfs.path)]
        }
        for (what, path) in needed where !fm.fileExists(atPath: path) {
            throw HomerunError.host("\(what) is missing at \(path)")
        }
    }

    public func start(name: String, environment: RunnerEnvironment, jitConfig: Redacted<String>,
                      onEvent: @escaping @Sendable (MachineEvent) -> Void) async throws -> any RunningMachine {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.vms, withIntermediateDirectories: true)
        try fm.createDirectory(at: paths.logs, withIntermediateDirectories: true)
        let request = HelperRequest(
            name: name, os: environment.os, rootfs: environment.rootfs, vmDirectory: paths.vms.appendingPathComponent(name).path,
            kernel: paths.kernel.path, initfs: paths.initfs.path, cpus: environment.cpus,
            memoryBytes: environment.memoryBytes, rosetta: environment.arch == .x64,
            cache: caches?.request(for: environment, vm: name, configured: cacheDirectory()))

        let logURL = paths.logs.appendingPathComponent("\(name).log")
        _ = fm.createFile(atPath: logURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let log = try FileHandle(forWritingTo: logURL)

        let process = Process()
        process.executableURL = paths.helper
        process.arguments = ["run"]
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = log

        let machine = HelperMachine(process: process, stdin: stdin, vmDirectory: request.vmDirectory,
                                    cacheClone: request.cache?.clone, grace: stopGrace)
        let parser = ParserBox()
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            log.write(data)
            for event in parser.feed(String(decoding: data, as: UTF8.self)) { onEvent(event) }
        }
        process.terminationHandler = { p in machine.exited(p.terminationStatus) }
        do { try process.run() } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            throw HomerunError.host("cannot start \(paths.helper.path): \(error)")
        }
        var payload = try JSONEncoder().encode(request)
        payload.append(0x0A)
        payload.append(Data(jitConfig.value.utf8))
        payload.append(0x0A)
        try stdin.fileHandleForWriting.write(contentsOf: payload)
        return machine
    }

    /// Runs one image build in a `homerun-vm provision` helper: the request goes over stdin, the
    /// helper's output (the setup script's, then its own) comes to `output` in order. Cancelling
    /// the calling task stops the helper, which stops the VM and deletes the unfinished image.
    public func provision(_ request: ProvisionRequest, output: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        try await runHelper("provision", request: request, output: output)
    }

    /// Runs `homerun-vm <verb>` like ``provision(_:output:)``, with `request` as its only input.
    public func runHelper(_ verb: String, request: some Encodable, output: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        let process = Process()
        process.executableURL = paths.helper
        process.arguments = [verb]
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stdout
        let exit = ExitBox()
        let reader = stdout.fileHandleForReading
        let lock = NSLock()
        reader.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            lock.withLock { output(String(decoding: data, as: UTF8.self)) }
        }
        process.terminationHandler = { p in exit.set(p.terminationStatus) }
        do { try process.run() } catch {
            reader.readabilityHandler = nil
            throw HomerunError.host("cannot start \(paths.helper.path): \(error)")
        }
        var payload = try JSONEncoder().encode(request)
        payload.append(0x0A)
        try stdin.fileHandleForWriting.write(contentsOf: payload)
        try? stdin.fileHandleForWriting.close()

        let grace = stopGrace
        let code = await withTaskCancellationHandler {
            await exit.wait()
        } onCancel: {
            process.terminate()
            Task {
                try? await Task.sleep(for: grace)
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        // Whatever the handler had not read yet.
        reader.readabilityHandler = nil
        let rest = reader.readDataToEndOfFile()
        if !rest.isEmpty { lock.withLock { output(String(decoding: rest, as: UTF8.self)) } }
        try Task.checkCancellation()
        return code
    }

    public func removeLeftovers() async -> Int {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: paths.vms, includingPropertiesForKeys: nil)) ?? []
        var removed = 0
        for item in items where (try? fm.removeItem(at: item)) != nil { removed += 1 }
        if let caches { _ = caches.removeClones(configured: cacheDirectory()) }
        return removed
    }
}

/// A process's exit code, waited for by any number of tasks.
public final class ExitBox: @unchecked Sendable {
    private let lock = NSLock()
    private var code: Int32?
    private var waiters: [CheckedContinuation<Int32, Never>] = []

    public init() {}

    /// The first value stays.
    public func set(_ value: Int32) {
        let pending: [CheckedContinuation<Int32, Never>] = lock.withLock {
            code = code ?? value
            defer { waiters = [] }
            return waiters
        }
        pending.forEach { $0.resume(returning: value) }
    }

    /// Nil while nothing was set.
    public var value: Int32? { lock.withLock { code } }

    public func wait() async -> Int32 {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let code { lock.unlock(); continuation.resume(returning: code) } else {
                waiters.append(continuation); lock.unlock()
            }
        }
    }
}

private final class ParserBox: @unchecked Sendable {
    private let lock = NSLock()
    private var parser = RunnerOutputParser()
    func feed(_ s: String) -> [MachineEvent] { lock.withLock { parser.feed(s) } }
}

/// One helper process. Closing its stdin or SIGTERM makes it stop the VM and exit.
final class HelperMachine: RunningMachine, @unchecked Sendable {
    private let process: Process
    private let stdin: Pipe
    private let vmDirectory: String
    private let cacheClone: String?
    private let grace: Duration
    private let lock = NSLock()
    private var exitCode: Int32?
    private var waiters: [CheckedContinuation<Int32, Never>] = []
    private var stopping = false

    init(process: Process, stdin: Pipe, vmDirectory: String, cacheClone: String? = nil, grace: Duration) {
        self.process = process
        self.stdin = stdin
        self.vmDirectory = vmDirectory
        self.cacheClone = cacheClone
        self.grace = grace
    }

    func exited(_ code: Int32) {
        try? stdin.fileHandleForWriting.close()
        let pending: [CheckedContinuation<Int32, Never>] = lock.withLock {
            exitCode = code
            defer { waiters = [] }
            return waiters
        }
        pending.forEach { $0.resume(returning: code) }
    }

    @discardableResult func waitUntilExit() async -> Int32 {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let exitCode { lock.unlock(); continuation.resume(returning: exitCode) } else {
                waiters.append(continuation); lock.unlock()
            }
        }
    }

    func stop() async {
        let alreadyExited = lock.withLock { () -> Bool in
            defer { stopping = true }
            return exitCode != nil || stopping
        }
        if !alreadyExited, process.isRunning {
            process.terminate()   // SIGTERM: the helper stops the runner, then the VM
            let killer = Task { [process, grace] in
                try? await Task.sleep(for: grace)
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
            await waitUntilExit()
            killer.cancel()
        } else {
            await waitUntilExit()
        }
        // The helper deletes them; a SIGKILLed helper cannot. A promoted clone is gone already.
        try? FileManager.default.removeItem(atPath: vmDirectory)
        if let cacheClone { try? FileManager.default.removeItem(atPath: cacheClone) }
    }
}
