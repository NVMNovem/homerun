import Darwin
import Foundation
import HomerunCore
import Virtualization

/// A macOS VM on disk: a folder with its disk, auxiliary storage (NVRAM), hardware model and machine
/// identifier. An image is such a folder; a job's VM is an APFS clone of it.
struct MacBundle: Sendable {
    let folder: URL

    var disk: URL { folder.appendingPathComponent("disk.img") }
    var auxiliaryStorage: URL { folder.appendingPathComponent("aux.img") }
    var hardwareModel: URL { folder.appendingPathComponent("hardware-model.bin") }
    var machineIdentifier: URL { folder.appendingPathComponent("machine-id.bin") }

    /// Clones this VM into `destination` with an identity of its own. Instant, and it takes only the
    /// space the clone changes (spike S3: under 100 MB for a small job).
    func clone(to destination: URL) throws -> MacBundle {
        let clone = MacBundle(folder: destination)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for (source, target) in [(disk, clone.disk), (auxiliaryStorage, clone.auxiliaryStorage), (hardwareModel, clone.hardwareModel)] {
            guard clonefile(source.path, target.path, 0) == 0 else {
                throw HomerunError.host("cannot clone \(source.path): \(String(cString: strerror(errno)))")
            }
        }
        try VZMacMachineIdentifier().dataRepresentation.write(to: clone.machineIdentifier)
        return clone
    }

    /// - Parameter share: a folder the guest can mount read-only by its tag.
    func configuration(cpus: Int, memoryBytes: UInt64, macAddress: VZMACAddress = .randomLocallyAdministered(),
                       share: (tag: String, folder: URL)? = nil) throws -> VZVirtualMachineConfiguration {
        guard let model = VZMacHardwareModel(dataRepresentation: try Data(contentsOf: hardwareModel)),
              let identifier = VZMacMachineIdentifier(dataRepresentation: try Data(contentsOf: machineIdentifier)) else {
            throw HomerunError.host("the macOS image in \(folder.path) is damaged; build it again")
        }
        guard model.isSupported else { throw HomerunError.host("this Mac cannot run the macOS image in \(folder.path)") }
        let platform = VZMacPlatformConfiguration()
        platform.hardwareModel = model
        platform.machineIdentifier = identifier
        platform.auxiliaryStorage = VZMacAuxiliaryStorage(url: auxiliaryStorage)

        let configuration = VZVirtualMachineConfiguration()
        configuration.platform = platform
        configuration.bootLoader = VZMacOSBootLoader()
        configuration.cpuCount = min(max(cpus, VZVirtualMachineConfiguration.minimumAllowedCPUCount),
                                     VZVirtualMachineConfiguration.maximumAllowedCPUCount)
        configuration.memorySize = memoryBytes
        // No window shows it, but the login session (simulators, UI tests) needs a display.
        let graphics = VZMacGraphicsDeviceConfiguration()
        graphics.displays = [VZMacGraphicsDisplayConfiguration(widthInPixels: 1920, heightInPixels: 1080, pixelsPerInch: 80)]
        configuration.graphicsDevices = [graphics]
        configuration.keyboards = [VZMacKeyboardConfiguration()]
        configuration.pointingDevices = [VZMacTrackpadConfiguration()]
        configuration.storageDevices = [VZVirtioBlockDeviceConfiguration(
            attachment: try VZDiskImageStorageDeviceAttachment(url: disk, readOnly: false))]
        let network = VZVirtioNetworkDeviceConfiguration()
        network.attachment = VZNATNetworkDeviceAttachment()
        network.macAddress = macAddress
        configuration.networkDevices = [network]
        configuration.socketDevices = [VZVirtioSocketDeviceConfiguration()]
        configuration.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        configuration.memoryBalloonDevices = [VZVirtioTraditionalMemoryBalloonDeviceConfiguration()]
        if let share {
            let device = VZVirtioFileSystemDeviceConfiguration(tag: share.tag)
            device.share = VZSingleDirectoryShare(directory: VZSharedDirectory(url: share.folder, readOnly: true))
            configuration.directorySharingDevices = [device]
        }
        try configuration.validate()
        return configuration
    }
}
