import Containerization
import ContainerizationExtras
import ContainerizationOS
import Darwin
import Foundation
import HomerunCore

/// One job's Linux VM, booted in this process through Apple's Containerization package: an APFS
/// clone of the environment's golden rootfs, our kernel, Apple's vminit, NAT networking. Runs the
/// runner's entrypoint with the JIT config in its environment only, streams its output to
/// `output`, and tears everything down when it exits or is told to stop. Adapted from spikes S1,
/// S7 and S8 (runner-spikes).
public final class LinuxVirtualMachine: @unchecked Sendable {
    private let request: HelperRequest
    private let output: FileHandle
    private let log: @Sendable (String) -> Void
    private var container: LinuxContainer?
    private let lock = NSLock()

    public init(request: HelperRequest, output: FileHandle = .standardOutput,
                log: @escaping @Sendable (String) -> Void) {
        self.request = request
        self.output = output
        self.log = log
    }

    /// Boots, runs the runner and returns its exit code. Always tears down, also on error.
    public func run(jitConfig: Redacted<String>) async throws -> Int32 {
        let vmDir = URL(fileURLWithPath: request.vmDirectory)
        try FileManager.default.createDirectory(at: vmDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: vmDir) }

        // APFS clone: instant and copy-on-write, about 4 MB per VM instead of a 4.4 GB copy (S8).
        let rootfsPath = vmDir.appendingPathComponent("rootfs.ext4").path
        guard clonefile(request.rootfs, rootfsPath, 0) == 0 else {
            throw HomerunError.host("cannot clone \(request.rootfs): \(String(cString: strerror(errno)))")
        }

        let vmm = VZVirtualMachineManager(
            kernel: Kernel(path: URL(fileURLWithPath: request.kernel), platform: .linuxArm),
            initialFilesystem: .block(format: "ext4", source: request.initfs, destination: "/", options: ["ro"]),
            rosetta: request.rosetta)
        var network = try VmnetNetwork()
        let interface = try network.createInterface(request.name)
        let request = request
        let output = output

        let container = try LinuxContainer(request.name, rootfs: .block(format: "ext4", source: rootfsPath, destination: "/"),
                                           vmm: vmm) { config in
            if let interface {
                config.interfaces = [interface]
                if let gateway = interface.ipv4Gateway { config.dns = .init(nameservers: [gateway.description]) }
            }
            config.bootLog = BootLog.file(path: vmDir.appendingPathComponent("boot.log"))
            config.cpus = request.cpus
            config.memoryInBytes = request.memoryBytes
            // The current entrypoint, not the image's copy: changes need no image rebuild.
            config.process.arguments = ["/bin/bash", "-c", ProvisionScript.entrypoint]
            config.process.workingDirectory = request.workingDirectory
            config.process.user = .init(username: request.user)
            // The JIT config goes into the entrypoint's environment only; it unsets it before
            // exec'ing the runner, so the job's steps never see it. Never argv, never a file.
            config.process.environmentVariables = ["PATH=\(request.path)", "HOME=/home/\(request.user)",
                                                   "JITCONFIG=\(jitConfig.value)"]
            config.process.stdout = PassThrough(handle: output)
            config.process.stderr = PassThrough(handle: output)
            // A small init as PID 1 forwards signals and reaps zombies. Without it the runner is
            // PID 1, and Linux drops a SIGTERM it has no handler for (S7).
            config.useInit = true
        }
        lock.withLock { self.container = container }

        let net = network
        func teardown() async {
            // Detached, so a cancelled caller cannot cut the teardown short.
            await Task.detached {
                var n = net
                try? await container.stop()
                do { try n.releaseInterface(request.name) } catch { self.log("release interface failed: \(error)") }
            }.value
        }

        do {
            try await container.create()
            try await container.start()
            log("VM \(request.name) started")
            let code = try await container.wait().exitCode
            log("runner exited with \(code)")
            await teardown()
            return code
        } catch {
            log("VM \(request.name) failed: \(error)")
            await teardown()
            throw error
        }
    }

    /// First call: SIGTERM to the runner, which deregisters and exits. Later calls stop the VM.
    public func stop(force: Bool) async {
        guard let container = lock.withLock({ self.container }) else { return }
        if force {
            try? await container.stop()
        } else {
            try? await container.kill(Signal(rawValue: SIGTERM))
        }
    }
}

/// Copies guest output to a file handle as it arrives.
private final class PassThrough: Writer, @unchecked Sendable {
    let handle: FileHandle
    init(handle: FileHandle) { self.handle = handle }
    func write(_ data: Data) throws { handle.write(data) }
    func close() throws {}
}
