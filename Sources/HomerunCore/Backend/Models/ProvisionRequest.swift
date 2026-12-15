import Foundation

/// What the agent tells `homerun-vm provision`: the only line on its stdin, as JSON. The helper
/// unpacks `baseImage` into `output`, boots it with `shareDirectory` at `/provision` (read-only),
/// runs `/provision/<script>` as root, and keeps `output` only if the script exits 0. Its stdout is
/// the script's output.
public struct ProvisionRequest: Sendable, Equatable, Codable {
    public var name: String
    public var baseImage: String
    public var shareDirectory: String
    public var script: String
    public var output: String
    /// Per-build directory (boot log). Deleted by the helper when it exits.
    public var vmDirectory: String
    public var kernel: String
    public var initfs: String
    /// Containerization's image store, for the base image.
    public var store: String
    public var cpus: Int
    public var memoryBytes: UInt64
    /// Size of the sparse ext4 file; jobs get this much disk.
    public var fileSystemBytes: UInt64

    public init(name: String, baseImage: String, shareDirectory: String, script: String, output: String,
                vmDirectory: String, kernel: String, initfs: String, store: String, cpus: Int = 4,
                memoryBytes: UInt64 = 4 * .gibibyte, fileSystemBytes: UInt64 = 64 * .gibibyte) {
        self.name = name
        self.baseImage = baseImage
        self.shareDirectory = shareDirectory
        self.script = script
        self.output = output
        self.vmDirectory = vmDirectory
        self.kernel = kernel
        self.initfs = initfs
        self.store = store
        self.cpus = cpus
        self.memoryBytes = memoryBytes
        self.fileSystemBytes = fileSystemBytes
    }
}
