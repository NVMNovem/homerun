import Foundation
import HomerunCore
import Virtualization

/// Installs macOS from Apple's restore image into a new VM folder, and finds the newest one. Runs in
/// a `homerun-vm` helper, the only program with the virtualization entitlement.
public final class MacInstaller: @unchecked Sendable {
    private let request: MacInstallRequest
    private let output: FileHandle
    private let queue = DispatchQueue(label: "com.novem.homerun.macos-install")
    private var installer: VZMacOSInstaller?

    public init(request: MacInstallRequest, output: FileHandle = .standardOutput) {
        self.request = request
        self.output = output
    }

    /// The newest macOS that runs in a VM on this Mac.
    public static func latest() async throws -> MacRestoreImage {
        try await withCheckedThrowingContinuation { continuation in
            VZMacOSRestoreImage.fetchLatestSupported { result in
                continuation.resume(with: result.map { image in
                    let version = image.operatingSystemVersion
                    let patch = version.patchVersion == 0 ? "" : ".\(version.patchVersion)"
                    return MacRestoreImage(version: "\(version.majorVersion).\(version.minorVersion)\(patch)",
                                           build: image.buildVersion, url: image.url)
                })
            }
        }
    }

    /// The new folder is deleted when the installation fails or is stopped.
    public func run() async throws {
        let bundle = MacBundle(folder: URL(fileURLWithPath: request.output))
        do {
            try await install(into: bundle)
        } catch {
            try? FileManager.default.removeItem(at: bundle.folder)
            throw MacGuest.explain(error)
        }
    }

    public func stop() {
        queue.async { self.installer?.progress.cancel() }
    }

    private func install(into bundle: MacBundle) async throws {
        let restoreImage = URL(fileURLWithPath: request.restoreImage)
        try await prepare(bundle, restoreImage: restoreImage)
        let configuration = try bundle.configuration(cpus: request.cpus, memoryBytes: request.memoryBytes)
        let output = output
        // Keeps the VM alive until the installer is done with it.
        let progress: Task<Void, Never> = await withCheckedContinuation { continuation in
            queue.async {
                let machine = VZVirtualMachine(configuration: configuration, queue: self.queue)
                let installer = VZMacOSInstaller(virtualMachine: machine, restoringFromImageAt: restoreImage)
                self.installer = installer
                let progress = installer.progress
                continuation.resume(returning: Task.detached {
                    while !Task.isCancelled {
                        output.write(Data((MacInstallRequest.progressLine(progress.fractionCompleted) + "\n").utf8))
                        try? await Task.sleep(for: .seconds(1))
                    }
                })
            }
        }
        defer { progress.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async {
                self.installer?.install { result in
                    self.installer = nil
                    continuation.resume(with: result)
                }
            }
        }
    }

    /// Writes the empty disk, NVRAM, hardware model and identity the restore image asks for.
    private func prepare(_ bundle: MacBundle, restoreImage: URL) async throws {
        let model: Data = try await withCheckedThrowingContinuation { continuation in
            VZMacOSRestoreImage.load(from: restoreImage) { result in
                continuation.resume(with: Result {
                    guard let needs = try result.get().mostFeaturefulSupportedConfiguration, needs.hardwareModel.isSupported else {
                        throw HomerunError.host("this Mac cannot run that macOS in a VM; update macOS on the Mac first")
                    }
                    return needs.hardwareModel.dataRepresentation
                })
            }
        }
        guard let hardwareModel = VZMacHardwareModel(dataRepresentation: model) else { throw HomerunError.host("unreadable hardware model") }
        try FileManager.default.createDirectory(at: bundle.folder, withIntermediateDirectories: true)
        try model.write(to: bundle.hardwareModel)
        try VZMacMachineIdentifier().dataRepresentation.write(to: bundle.machineIdentifier)
        _ = try VZMacAuxiliaryStorage(creatingStorageAt: bundle.auxiliaryStorage, hardwareModel: hardwareModel)
        guard FileManager.default.createFile(atPath: bundle.disk.path, contents: nil) else {
            throw HomerunError.host("cannot write \(bundle.disk.path)")
        }
        let disk = try FileHandle(forWritingTo: bundle.disk)
        try disk.truncate(atOffset: request.diskBytes)   // sparse
        try disk.close()
    }
}
