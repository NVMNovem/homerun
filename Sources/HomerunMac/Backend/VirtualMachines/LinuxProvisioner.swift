import Containerization
import ContainerizationExtras
import ContainerizationOCI
import ContainerizationOS
import Darwin
import Foundation
import HomerunCore

/// One image build (spike S8, plan B): unpacks a stock image into a new sparse ext4, boots it with
/// the build's files shared read-only at `/provision`, runs the setup script as root, and keeps the
/// ext4 only if the script succeeds. Runs in a `homerun-vm provision` helper.
public final class LinuxProvisioner: @unchecked Sendable {
    private let request: ProvisionRequest
    private let output: FileHandle
    private let log: @Sendable (String) -> Void
    private var container: LinuxContainer?
    private let lock = NSLock()

    public init(request: ProvisionRequest, output: FileHandle = .standardOutput, log: @escaping @Sendable (String) -> Void) {
        self.request = request
        self.output = output
        self.log = log
    }

    /// Builds the image and returns the script's exit code. The output file is deleted unless the
    /// script exited 0.
    public func run() async throws -> Int32 {
        let fm = FileManager.default
        let vmDir = URL(fileURLWithPath: request.vmDirectory)
        try fm.createDirectory(at: vmDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: vmDir) }
        guard !fm.fileExists(atPath: request.output) else { throw HomerunError.host("\(request.output) exists") }
        var keep = false
        defer { if !keep { try? fm.removeItem(atPath: request.output) } }

        log("preparing the base image \(request.baseImage)")
        try fm.createDirectory(atPath: request.store, withIntermediateDirectories: true)
        let store = try ImageStore(path: URL(fileURLWithPath: request.store))
        let image = try await store.get(reference: request.baseImage, pull: true)
        // x64 (M3.5): an amd64 userland on the arm64 kernel, run through Rosetta (spike S5).
        let platform = Platform(arch: request.arch == .x64 ? "amd64" : "arm64", os: "linux")
        let rootfs = try await EXT4Unpacker(blockSizeInBytes: request.fileSystemBytes)
            .unpack(image, for: platform, at: URL(fileURLWithPath: request.output))
        log("base image unpacked; starting the build VM")

        let vmm = VZVirtualMachineManager(
            kernel: Kernel(path: URL(fileURLWithPath: request.kernel), platform: .linuxArm),
            initialFilesystem: .block(format: "ext4", source: request.initfs, destination: "/", options: ["ro"]),
            rosetta: request.arch == .x64)
        var network = try VmnetNetwork()
        let interface = try network.createInterface(request.name)
        let request = request
        let output = output

        let container = try LinuxContainer(request.name, rootfs: rootfs, vmm: vmm) { config in
            if let interface {
                config.interfaces = [interface]
                if let gateway = interface.ipv4Gateway { config.dns = .init(nameservers: [gateway.description]) }
            }
            config.bootLog = BootLog.file(path: vmDir.appendingPathComponent("boot.log"))
            config.cpus = request.cpus
            config.memoryInBytes = request.memoryBytes
            config.process.arguments = ["/bin/bash", "-euo", "pipefail", "/provision/\(request.script)"]
            config.process.workingDirectory = "/"
            config.process.user = .init(uid: 0, gid: 0)
            config.process.environmentVariables = [
                "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
                "HOME=/root", "DEBIAN_FRONTEND=noninteractive",
            ]
            config.process.stdout = ProvisionOutput(handle: output)
            config.process.stderr = ProvisionOutput(handle: output)
            config.mounts.append(.share(source: request.shareDirectory, destination: "/provision", options: ["ro"]))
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
            let code = try await container.wait().exitCode
            await teardown()
            keep = code == 0
            log(code == 0 ? "image ready" : "the setup script exited with \(code)")
            return code
        } catch {
            log("build VM failed: \(error)")
            await teardown()
            throw error
        }
    }

    /// Stops the build VM (the helper was told to stop).
    public func stop() async {
        guard let container = lock.withLock({ self.container }) else { return }
        try? await container.stop()
    }
}

private final class ProvisionOutput: Writer, @unchecked Sendable {
    let handle: FileHandle
    init(handle: FileHandle) { self.handle = handle }
    func write(_ data: Data) throws { handle.write(data) }
    func close() throws {}
}
