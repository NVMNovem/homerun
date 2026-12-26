import Foundation
import HomerunCore

/// One job's macOS VM, booted in this process through Virtualization.framework: an APFS clone of
/// the environment's image, headless, with NAT networking. The guest agent in the image gets the
/// JIT config over vsock and streams the runner's output back. The clone is deleted at the end.
/// Adapted from spike S3 (runner-spikes).
public final class MacVirtualMachine: @unchecked Sendable {
    /// Boot to the guest agent answering took 10 to 13 s in S3; a busy Mac may need far longer.
    static let bootTimeout: Duration = .seconds(180)
    /// After asking the runner to stop. The agent then removes it on GitHub, so it need not finish.
    static let stopGrace: Duration = .seconds(5)

    private let request: HelperRequest
    private let output: FileHandle
    private let log: @Sendable (String) -> Void
    private let lock = NSLock()
    private var guest: MacGuest?
    private var link: GuestLink?
    private var stopRequested = false

    public init(request: HelperRequest, output: FileHandle = .standardOutput, log: @escaping @Sendable (String) -> Void) {
        self.request = request
        self.output = output
        self.log = log
    }

    /// Boots, runs the runner and returns its exit code. Always deletes the VM, also on error.
    public func run(jitConfig: Redacted<String>) async throws -> Int32 {
        let folder = URL(fileURLWithPath: request.vmDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let clone = try MacBundle(folder: URL(fileURLWithPath: request.rootfs)).clone(to: folder.appendingPathComponent("vm"))
        let guest = MacGuest(try clone.configuration(cpus: request.cpus, memoryBytes: request.memoryBytes))
        let stopped = lock.withLock { () -> Bool in
            self.guest = guest
            return stopRequested
        }
        guard !stopped else { throw CancellationError() }
        do {
            try await guest.start()
            log("VM \(request.name) started")
            let connection = try await connectToAgent(guest)
            let code = try await runJob(over: connection, on: guest, jitConfig: jitConfig)
            log("runner exited with \(code)")
            await guest.stop()
            return code
        } catch {
            log("VM \(request.name) failed: \(error)")
            await guest.stop()
            throw error
        }
    }

    /// Tries until the guest agent listens.
    private func connectToAgent(_ guest: MacGuest) async throws -> GuestConnection {
        let deadline = ContinuousClock.now + Self.bootTimeout
        while true {
            do { return try await guest.connect(port: GuestMessage.port) } catch {
                if guest.hasEnded {
                    throw HomerunError.host("the macOS VM ended while it was starting: \(await guest.waitUntilEnded() ?? "it was stopped")")
                }
                guard ContinuousClock.now < deadline else {
                    throw HomerunError.host("the macOS VM started, but its guest agent did not answer within \(Self.bootTimeout). Build the image again.")
                }
                try await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func runJob(over connection: GuestConnection, on guest: MacGuest, jitConfig: Redacted<String>) async throws -> Int32 {
        let link = GuestLink(descriptor: connection.descriptor)
        let alreadyStopping = lock.withLock { () -> Bool in
            self.link = link
            return stopRequested
        }
        if alreadyStopping { throw CancellationError() }
        let output = output
        // The first of: the runner's exit, or the VM ending under it.
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, any Error>) in
            let once = Once(continuation)
            Thread.detachNewThread {
                once.resume(Result { try link.run(jitConfig: jitConfig, entrypoint: MacProvisionScript.entrypoint) { output.write($0) } })
                connection.close()
            }
            Task {
                let reason = await guest.waitUntilEnded()
                once.resume(.failure(HomerunError.host("the macOS VM ended before the runner did: \(reason ?? "it was stopped")")))
            }
        }
    }

    /// First call: asks the runner to stop, and turns the VM off shortly after. `force`: at once.
    public func stop(force: Bool) async {
        let (guest, link) = lock.withLock {
            stopRequested = true
            return (self.guest, self.link)
        }
        if !force, let link {
            link.requestStop()
            try? await Task.sleep(for: Self.stopGrace)
        }
        await guest?.stop()
    }
}

/// Resumes a continuation once; later results are dropped.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Int32, any Error>?
    init(_ continuation: CheckedContinuation<Int32, any Error>) { self.continuation = continuation }
    func resume(_ result: Result<Int32, any Error>) {
        let waiting = lock.withLock { () -> CheckedContinuation<Int32, any Error>? in
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(with: result)
    }
}
