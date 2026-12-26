import Foundation

/// What the agent tells one `homerun-vm` helper: the first line on the helper's stdin, as JSON.
/// The second line is the JIT config. Then stdin stays open: when it closes (the agent died), the
/// helper stops its VM and exits, so a crashed agent leaves no VM running.
public struct HelperRequest: Sendable, Equatable, Codable {
    public var name: String
    /// macOS VMs run in Virtualization.framework and use neither `kernel`, `initfs`, `user`,
    /// `workingDirectory`, `path` nor `cache`.
    public var os: RunnerOS
    /// What this VM clones (APFS clonefile): a golden ext4 rootfs, or for macOS a VM bundle folder.
    public var rootfs: String
    /// Per-VM directory (the clone, boot log). Deleted by the helper when it exits.
    public var vmDirectory: String
    public var kernel: String
    public var initfs: String
    public var cpus: Int
    public var memoryBytes: UInt64
    public var rosetta: Bool
    // The runner process inside the VM (matches the image's setup script). It runs
    // `ProvisionScript.entrypoint`.
    public var user: String
    public var workingDirectory: String
    public var path: String
    /// The environment's build cache, mounted at ``ProvisionScript/workFolder``. Nil: no cache.
    public var cache: CacheRequest?

    public init(name: String, os: RunnerOS = .linux, rootfs: String, vmDirectory: String, kernel: String, initfs: String,
                cpus: Int, memoryBytes: UInt64, rosetta: Bool = false, user: String = "runner",
                workingDirectory: String = "/home/runner/actions-runner",
                path: String = "/opt/swift/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
                cache: CacheRequest? = nil) {
        self.name = name
        self.os = os
        self.rootfs = rootfs
        self.vmDirectory = vmDirectory
        self.kernel = kernel
        self.initfs = initfs
        self.cpus = cpus
        self.memoryBytes = memoryBytes
        self.rosetta = rosetta
        self.user = user
        self.workingDirectory = workingDirectory
        self.path = path
        self.cache = cache
    }
}
