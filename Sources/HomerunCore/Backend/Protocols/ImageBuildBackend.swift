import Foundation

/// What ``ImageBuilder`` needs from the Mac: downloads, the kernel and init filesystem, and a build
/// VM (`homerun-vm provision`). Tests use a fake.
public protocol ImageBuildBackend: Sendable {
    /// The newest actions/runner release, like `2.338.2`.
    func latestRunnerVersion() async throws -> String
    /// Downloads `item` into `directory` unless a complete copy is there. Resumes after a dropped
    /// connection. `progress` gets 0...1.
    func download(_ item: ProvisionDownload, into directory: URL,
                  progress: @escaping @Sendable (Double) -> Void) async throws
    /// Puts the Linux kernel for job VMs in place if it is missing (checksummed download).
    func ensureKernel(progress: @escaping @Sendable (Double) -> Void) async throws
    /// Unpacks the guest init filesystem if it is missing.
    func ensureInitFilesystem() async throws
    /// Runs one build VM. `output` gets the script's output as it arrives, in order. Cancelling
    /// the calling task stops the VM. Returns the script's exit code.
    func provision(_ request: ProvisionRequest, output: @escaping @Sendable (String) -> Void) async throws -> Int32
    /// Why this Mac cannot build macOS images, for a person; nil when it can.
    var macOSBuildProblem: String? { get }
    /// The newest macOS Apple offers for VMs on this Mac.
    func latestMacOS() async throws -> MacRestoreImage
    /// Installs macOS into a new VM folder. Cancelling the calling task stops it. Returns the
    /// installer's exit code.
    func installMacOS(_ request: MacInstallRequest, output: @escaping @Sendable (String) -> Void) async throws -> Int32
    /// Bytes a (sparse) file or a folder of them really takes on disk.
    func allocatedBytes(of path: String) -> UInt64
}
